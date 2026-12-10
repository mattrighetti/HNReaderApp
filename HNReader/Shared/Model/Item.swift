//
//  Item.swift
//  HNReader
//
//  Created by Mattia Righetti on 12/06/21.
//

import Foundation

/**
 Stories, comments, jobs, Ask HNs and even polls are items. They're identified by their ids, which are unique integers.

 For example, a story: https://hacker-news.firebaseio.com/v0/item/8863.json?print=pretty
 ```json
 {
   "by" : "dhouston",
   "descendants" : 71,
   "id" : 8863,
   "kids" : [ 8952, 9224, 8917, 8884, 8887, 8943, 8869, 8958, 9005, 9671, 8940, 9067, 8908, 9055, 8865, 8881, 8872, 8873, 8955, 10403, 8903, 8928, 9125, 8998, 8901, 8902, 8907, 8894, 8878, 8870, 8980, 8934, 8876 ],
   "score" : 111,
   "time" : 1175714200,
   "title" : "My YC app: Dropbox - Throw away your USB drive",
   "type" : "story",
   "url" : "http://www.getdropbox.com/u/2/screencast.html"
 }
 ```
 */
public struct Item: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let deleted: Bool?
    public let type: ItemType?
    public let by: String?
    public let time: Int?
    public let text: String?
    public let dead: Bool?
    public let parent: Int?
    public let poll: Bool?
    public let kids: [Int]?
    public let url: String?
    public let score: Int?
    public let title: String?
    public let parts: [Int]?
    public let descendants: Int?

    private static let discussionHost = "news.ycombinator.com"

    public var discussionURL: URL {
        URL(string: "https://\(Self.discussionHost)/item?id=\(id)")!
    }

    static func discussionID(from url: URL) -> Int? {
        guard
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased(),
            scheme == "https" || scheme == "http",
            components.host?.lowercased() == discussionHost,
            components.path == "/item",
            components.user == nil, components.password == nil,
            components.port == nil || components.port == (scheme == "https" ? 443 : 80)
        else {
            return nil
        }

        let ids = components.queryItems?.filter { $0.name == "id" } ?? []
        guard
            ids.count == 1, let value = ids.first?.value,
            value.allSatisfy(\.isNumber), let id = Int(value), id > 0
        else {
            return nil
        }

        return id
    }

    public var articleURL: URL? {
        guard
            let url, let parsed = URL(string: url),
            ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""),
            parsed.host != nil
        else {
            return nil
        }

        return parsed
    }

    public var urlHost: String? {
        guard let host = articleURL?.host else {
            return nil
        }

        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public var scoreString: String? {
        guard let score = score else {
            return nil
        }

        return "\(score)"
    }

    public var timeStringRepresentation: String? {
        guard let time else {
            return nil
        }

        return Date()
            .timeElapsedStringRepresentation(since: Date(timeIntervalSince1970: TimeInterval(time)))
    }

    var isVisibleComment: Bool {
        deleted != true && dead != true
    }
}

extension Item {
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        deleted = try values.decodeIfPresent(Bool.self, forKey: .deleted)
        type = try values.decodeIfPresent(ItemType.self, forKey: .type)
        by = try values.decodeIfPresent(String.self, forKey: .by)
        time = try values.decodeIfPresent(Int.self, forKey: .time)
        text = try values.decodeIfPresent(String.self, forKey: .text)
        dead = try values.decodeIfPresent(Bool.self, forKey: .dead)
        parent = try values.decodeIfPresent(Int.self, forKey: .parent)
        poll = try values.decodeIfPresent(Bool.self, forKey: .poll)
        kids = try values.decodeIfPresent([Int].self, forKey: .kids)
        url = try values.decodeIfPresent(String.self, forKey: .url)
        score = try values.decodeIfPresent(Int.self, forKey: .score)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        do {
            parts = try values.decodeIfPresent([Int].self, forKey: .parts)
        } catch DecodingError.typeMismatch {
            // Older snapshots could encode a single option ID.
            parts = [try values.decode(Int.self, forKey: .parts)]
        }
        descendants = try values.decodeIfPresent(Int.self, forKey: .descendants)
    }
}

public enum ItemType: String, Codable, Sendable {
    case poll
    case job
    case story
    case comment
    case pollopt
}
