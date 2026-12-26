//
//  HackerNews.swift
//  HNReader
//
//  Created by Mattia Righetti on 12/06/21.
//

import Foundation

/// HackerNews endpoint data structure
enum HackerNews {
    static let endpoint = "https://hacker-news.firebaseio.com/v0"

    /// HackerNews REST API methods
    enum API {
        enum Search: String, Sendable {
            case relevance = "search"
            case newest = "search_by_date"

            func urlString(query: String, page: Int) -> String? {
                var components = URLComponents()
                components.scheme = "https"
                components.host = "hn.algolia.com"
                components.path = "/api/v1/\(rawValue)"
                components.queryItems = [
                    URLQueryItem(name: "query", value: query),
                    URLQueryItem(name: "tags", value: "story"),
                    URLQueryItem(name: "page", value: String(page)),
                ]
                // Form-style query decoding treats a literal plus as a space.
                components.percentEncodedQuery = components.percentEncodedQuery?
                    .replacingOccurrences(of: "+", with: "%2B")
                return components.string
            }
        }

        /// HackerNews User REST API methods
        enum User {
            case id(String)
            case created(String)

            var urlString: String {
                switch self {
                case let .id(userId):
                    return "\(HackerNews.endpoint)/user/\(userId).json"
                case let .created(userId):
                    return "\(HackerNews.endpoint)/user/\(userId)/created.json"
                }
            }
        }

        /// HackerNews Stories REST API methods
        enum Stories: String {
            case top
            case new
            case best
            case ask
            case job
            case show

            var urlString: String {
                "\(HackerNews.endpoint)/\(rawValue)stories.json"
            }
        }

        /// HackerNews Item REST API methods
        enum Item {
            case id(Int)

            var urlString: String {
                switch self {
                case let .id(storyId):
                    return "\(HackerNews.endpoint)/item/\(storyId).json"
                }
            }
        }
    }
}
