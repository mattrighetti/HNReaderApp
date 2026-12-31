enum ArticleExtractor {
    /// Parse in an inert document and copy only structural markup, text and HTTP(S) links.
    /// Creating fresh elements drops event handlers, remote styles and embedded content.
    static let script = #"""
        if (plainText) {
            if (!source.trim()) return null;
            const pre = document.createElement("pre");
            pre.textContent = source;
            document.body.append(pre);
            return [];
        }

        const doc = document.implementation.createHTMLDocument();
        doc.documentElement.innerHTML = source;
        const candidates = 'article,main,[role="main"],[itemprop="articleBody"]';
        const password = doc.querySelector('input[type="password"]');
        const loginRoot = password && (password.closest(candidates) || doc.body);
        doc.querySelectorAll("script,style,template,nav,aside,footer,form,iframe,object,embed,svg,video,audio," +
                             "button,select,textarea,[hidden],[aria-hidden=true]")
            .forEach(el => el.remove());
        if (!doc.body) return null;

        // Score each text node only for its closest candidate. Otherwise a main
        // containing a full article and several related cards always wins.
        const scores = new Map();
        const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
            const parent = walker.currentNode.parentElement;
            const text = walker.currentNode.data.trim();
            if (!text || parent.closest("noscript,a,h1,h2,h3,h4,h5,h6")) continue;
            const candidate = parent.closest(candidates) || doc.body;
            const weight = parent.closest("p,pre,blockquote") ? 2 : 1;
            scores.set(candidate, (scores.get(candidate) || 0) + weight * text.length);
        }
        // Outside text (often comments) is a fallback, never a competitor
        // for a semantic container with its own readable prose.
        let root = doc.body;
        for (const [candidate, score] of scores) {
            if (candidate !== doc.body && (root === doc.body || score > scores.get(root))) root = candidate;
        }
        const best = scores.get(root) || 0;

        // Prune only short, standalone teasers. A wrapper can score zero
        // when all its prose belongs to a nested articleBody.
        if (root !== doc.body) {
            const teaserLimit = Math.min(best / 4, 160);
            for (const article of root.querySelectorAll("article")) {
                if ((scores.get(article) || 0) < teaserLimit && !article.querySelector(candidates)) article.remove();
            }
        }

        // Keep short posts, but reject obvious sign-in forms and teaser pages.
        const text = root.textContent.trim().replace(/\s+/g, " ");
        const prompt = /(sign ?in|log ?in|subscribe|register) to (continue|keep reading|read|access|unlock)\b/i;
        const paywall = /(subscribers|members)[ -]only\b|this (post|article|content) is (only )?for (paid )?(subscribers|members)\b/i;
        if (text.length < 1000 && (prompt.test(text) || paywall.test(text))) return "restricted";
        if (/^(sign ?in|log ?in|subscribe)$/i.test(text) || (loginRoot === root && text.length < 200)) return "restricted";
        if (!best || /^(loading|just a moment)[.…]*$/i.test(text) ||
            (text.length < 200 && /enable javascript to (continue|view|run)/i.test(text))) return null;

        if (!root.querySelector("h1") && doc.title) {
            const title = document.createElement("h1");
            title.textContent = doc.title;
            document.body.append(title);
        }
        const tags = new Set((
            "p div section article header h1 h2 h3 h4 h5 h6 blockquote br hr ol ul li dl dt dd b strong " +
            "i em code pre kbd sub sup del mark figure figcaption table thead tbody tr th td details summary a img"
        ).split(" "));
        const images = [];
        function resolve(value) {
            if (!value?.trim()) return null;
            try {
                const url = new URL(value, base);
                if (["https:", "http:"].includes(url.protocol) && !url.username && !url.password) return url.href;
            } catch {}
            return null;
        }
        function bestSource(set) {
            if (!set) return null;
            // Read the URL as a token so a comma inside a data URL never turns
            // its payload into a relative URL. Prefer up to 1600w or 2x.
            let best = null, score = -Infinity;
            for (const [, token, descriptor] of set.matchAll(/([^\s,]\S*)(?:(?<!,)\s+([^,]*))?/g)) {
                const url = resolve(token.replace(/,+$/, ""));
                const match = /^(\d+(?:\.\d+)?|\.\d+)(w|x)$/.exec(descriptor?.trim() || "1x");
                if (!url || !match) continue;
                const width = Number(match[1]) * (match[2] === "x" ? 800 : 1);
                // If every variant is oversized, take the smallest one.
                const rank = width <= 1600 ? width : -width;
                if (width > 0 && rank > score) {
                    best = url;
                    score = rank;
                }
            }
            return best;
        }
        function imageURL(img) {
            if (img.parentElement?.localName === "picture") {
                for (const source of img.parentElement.querySelectorAll("source")) {
                    if (source.media && !matchMedia(source.media).matches) continue;
                    if (source.type && !/^image\/(jpeg|png|gif|webp|avif)$/i.test(source.type)) continue;
                    const url = bestSource(source.dataset.srcset) || bestSource(source.getAttribute("srcset")) ||
                        resolve(source.dataset.src) || resolve(source.getAttribute("src"));
                    if (url) return url;
                }
            }
            return bestSource(img.dataset.srcset) || bestSource(img.getAttribute("srcset")) ||
                resolve(img.dataset.src) || resolve(img.getAttribute("src"));
        }

        // Some parsers leave noscript contents as raw text. Parse those only in
        // the inert document, and send just the images through the same whitelist.
        for (const fallback of root.querySelectorAll("noscript")) {
            const template = doc.createElement("template");
            template.innerHTML = fallback.innerHTML;
            const pictures = [...template.content.querySelectorAll("img")].map(img => {
                const replacement = doc.createElement("img");
                replacement.dataset.src = imageURL(img) || "";
                replacement.alt = img.alt;
                return replacement;
            });
            const previous = fallback.previousElementSibling;
            if (pictures.length && previous?.matches("img")) {
                const url = imageURL(previous);
                if (!url || url === pictures[0].dataset.src || /\/(placeholder|spacer|blank)\./i.test(url)) {
                    if (!pictures[0].alt) pictures[0].alt = previous.alt;
                    previous.remove();
                }
            }
            fallback.replaceWith(...pictures);
        }
        function copy(node, parent) {
            if (node.nodeType === Node.TEXT_NODE) {
                parent.append(node.data);
                return;
            }
            if (node.nodeType !== Node.ELEMENT_NODE) return;
            const tag = node.localName;
            if (tags.has(tag)) {
                const el = document.createElement(tag);
                if (tag === "a") {
                    const href = resolve(node.getAttribute("href"));
                    if (href) el.href = href;
                } else if (tag === "img") {
                    const src = imageURL(node);
                    el.alt = node.getAttribute("alt") || "";
                    if (!src || images.length >= 8) {
                        parent.append(el.alt);
                        return;
                    }
                    images.push(src);
                }
                parent.append(el);
                parent = el;
            }
            for (const child of node.childNodes) copy(child, parent);
        }
        copy(root, document.body);
        return images;
        """#
}
