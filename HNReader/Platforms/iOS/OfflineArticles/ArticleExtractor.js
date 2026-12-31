// Extracts a readable article into document.body.
// Returns image URLs to fill the image placeholders, "restricted" for
// login/paywall pages, or null when there is no readable content.

const CANDIDATES = 'article,main,[role="main"],[itemprop="articleBody"]';
const REMOVED_ELEMENTS =
    "script,style,template,nav,aside,footer,form,iframe,object,embed,svg,video,audio," +
    "button,select,textarea,[hidden],[aria-hidden=true]";
const ALLOWED_TAGS = new Set((
    "p div section article header h1 h2 h3 h4 h5 h6 blockquote br hr ol ul li dl dt dd b strong " +
    "i em code pre kbd sub sup del mark figure figcaption table thead tbody tr th td details summary a img"
).split(" "));
const MAX_IMAGES = 8;

const PROMPT_PATTERN = /(sign ?in|log ?in|subscribe|register) to (continue|keep reading|read|access|unlock)\b/i;
const PAYWALL_PATTERN = /(subscribers|members)[ -]only\b|this (post|article|content) is (only )?for (paid )?(subscribers|members)\b/i;
const PLACEHOLDER_URL = /\/(placeholder|spacer|blank)\./i;

// Plain text is already safe content: render it verbatim and report no images.
function renderPlainText(text) {
    if (!text.trim()) return null;
    const pre = document.createElement("pre");
    pre.textContent = text;
    document.body.append(pre);
    return [];
}

// Parse HTML into an inert document so scripts and subresources do not run.
function parseDocument(html) {
    const doc = document.implementation.createHTMLDocument();
    doc.documentElement.innerHTML = html;
    return doc;
}

// Find the content container that owns a password field, if the page has one.
function findLoginRoot(doc) {
    const password = doc.querySelector('input[type="password"]');
    return password ? (password.closest(CANDIDATES) || doc.body) : null;
}

// Drop non-content elements before scoring so navigation and widgets don't compete with prose.
function removeBoilerplate(doc) {
    doc.querySelectorAll(REMOVED_ELEMENTS).forEach(el => el.remove());
}

// Score readable text for each semantic candidate. Each text node is credited only
// to its closest candidate, so a main with an article and related cards doesn't always win.
function scoreCandidates(doc) {
    const scores = new Map();
    const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
        const parent = walker.currentNode.parentElement;
        const text = walker.currentNode.data.trim();
        if (!text || parent.closest("noscript,a,h1,h2,h3,h4,h5,h6")) continue;
        const candidate = parent.closest(CANDIDATES) || doc.body;
        const weight = parent.closest("p,pre,blockquote") ? 2 : 1;
        scores.set(candidate, (scores.get(candidate) || 0) + weight * text.length);
    }
    return scores;
}

// Choose the highest-scoring semantic candidate, falling back to body when none has prose.
// Outside text is a fallback, never a competitor for a semantic container with its own prose.
function pickContentRoot(doc, scores) {
    let root = doc.body;
    for (const [candidate, score] of scores) {
        if (candidate !== doc.body && (root === doc.body || score > scores.get(root))) root = candidate;
    }
    return root;
}

// Prune only short, standalone teasers. A wrapper can score zero
// when all its prose belongs to a nested articleBody.
function pruneTeaserArticles(doc, root, scores, best) {
    if (root === doc.body) return;
    const teaserLimit = Math.min(best / 4, 160);
    for (const article of root.querySelectorAll("article")) {
        if ((scores.get(article) || 0) < teaserLimit && !article.querySelector(CANDIDATES)) article.remove();
    }
}

// Flatten the selected root into normalized text for paywall/loading checks.
function readableText(root) {
    return root.textContent.trim().replace(/\s+/g, " ");
}

// Return "restricted" for obvious sign-in and paywall pages; short posts are allowed.
function restrictionReason(text, root, loginRoot) {
    if (text.length < 1000 && (PROMPT_PATTERN.test(text) || PAYWALL_PATTERN.test(text))) return "restricted";
    if (/^(sign ?in|log ?in|subscribe)$/i.test(text) || (loginRoot === root && text.length < 200)) return "restricted";
    return null;
}

// Reject empty, loading-placeholder, and JavaScript-required pages.
function hasNoReadableContent(text, best) {
    return !best || /^(loading|just a moment)[.…]*$/i.test(text) ||
        (text.length < 200 && /enable javascript to (continue|view|run)/i.test(text));
}

// Add the document title as an h1 when the extracted content has no heading.
function appendMissingTitle(doc, root) {
    if (root.querySelector("h1") || !doc.title) return;
    const title = document.createElement("h1");
    title.textContent = doc.title;
    document.body.append(title);
}

// Resolve a URL against the page base and allow only credential-free HTTP(S) URLs.
function resolveURL(value) {
    if (!value?.trim()) return null;
    try {
        const url = new URL(value, base);
        if (["https:", "http:"].includes(url.protocol) && !url.username && !url.password) return url.href;
    } catch {}
    return null;
}

// Choose the best URL from a srcset/data-srcset, preferring up to 1600w or 2x.
function pickSrcsetURL(set) {
    if (!set) return null;
    // Read the URL as a token so a comma inside a data URL never turns
    // its payload into a relative URL. Prefer up to 1600w or 2x.
    let best = null, score = -Infinity;
    for (const [, token, descriptor] of set.matchAll(/([^\s,]\S*)(?:(?<!,)\s+([^,]*))?/g)) {
        const url = resolveURL(token.replace(/,+$/, ""));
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

// Find the best safe image URL, including <picture> sources and lazy-load attributes.
function imageURL(img) {
    if (img.parentElement?.localName === "picture") {
        for (const source of img.parentElement.querySelectorAll("source")) {
            if (source.media && !matchMedia(source.media).matches) continue;
            if (source.type && !/^image\/(jpeg|png|gif|webp|avif)$/i.test(source.type)) continue;
            const url = pickSrcsetURL(source.dataset.srcset) || pickSrcsetURL(source.getAttribute("srcset")) ||
                resolveURL(source.dataset.src) || resolveURL(source.getAttribute("src"));
            if (url) return url;
        }
    }
    return pickSrcsetURL(img.dataset.srcset) || pickSrcsetURL(img.getAttribute("srcset")) ||
        resolveURL(img.dataset.src) || resolveURL(img.getAttribute("src"));
}

// Drop a lazy-load placeholder image when its noscript fallback provides the real one.
function removePlaceholderBesideNoscript(fallback, pictures) {
    const previous = fallback.previousElementSibling;
    if (!pictures.length || !previous?.matches("img")) return;
    const url = imageURL(previous);
    if (!url || url === pictures[0].dataset.src || PLACEHOLDER_URL.test(url)) {
        if (!pictures[0].alt) pictures[0].alt = previous.alt;
        previous.remove();
    }
}

// Replace noscript fallbacks with safe image placeholders for their images.
// Some parsers leave noscript contents as raw text, so parse them only in the
// inert document and pass just the images through the same URL whitelist.
function replaceNoscriptImages(doc, root) {
    for (const fallback of root.querySelectorAll("noscript")) {
        const template = doc.createElement("template");
        template.innerHTML = fallback.innerHTML;
        const pictures = [...template.content.querySelectorAll("img")].map(img => {
            const replacement = doc.createElement("img");
            replacement.dataset.src = imageURL(img) || "";
            replacement.alt = img.alt;
            return replacement;
        });
        removePlaceholderBesideNoscript(fallback, pictures);
        fallback.replaceWith(...pictures);
    }
}

// Copy the root into document.body using the tag whitelist, returning image URLs
// in DOM order so the caller can replace their placeholders.
function copySanitized(root) {
    const images = [];

    // Recursively copy allowed elements and text; unknown elements are unwrapped.
    function copy(node, parent) {
        if (node.nodeType === Node.TEXT_NODE) {
            parent.append(node.data);
            return;
        }
        if (node.nodeType !== Node.ELEMENT_NODE) return;
        const tag = node.localName;
        if (ALLOWED_TAGS.has(tag)) {
            const el = document.createElement(tag);
            if (tag === "a") {
                const href = resolveURL(node.getAttribute("href"));
                if (href) el.href = href;
            } else if (tag === "img") {
                const src = imageURL(node);
                el.alt = node.getAttribute("alt") || "";
                if (!src || images.length >= MAX_IMAGES) {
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
}

if (plainText) return renderPlainText(source);

const doc = parseDocument(source);
const loginRoot = findLoginRoot(doc);
removeBoilerplate(doc);
if (!doc.body) return null;

const scores = scoreCandidates(doc);
const root = pickContentRoot(doc, scores);
const best = scores.get(root) || 0;
pruneTeaserArticles(doc, root, scores, best);

const text = readableText(root);
const restricted = restrictionReason(text, root, loginRoot);
if (restricted) return restricted;
if (hasNoReadableContent(text, best)) return null;

appendMissingTitle(doc, root);
replaceNoscriptImages(doc, root);
return copySanitized(root);
