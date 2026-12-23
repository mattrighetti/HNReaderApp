//
//  User.swift
//  HNReader
//
//  Created by Mattia Righetti on 12/06/21.
//

import Foundation

public struct User: Decodable, Sendable {
    public let id: String
    public let created: Int
    public let karma: Int
    public let about: String?
    public let submitted: [Int]?

    static func isNew(created: Int, at time: Int) -> Bool {
        guard created > 0, time >= created else { return false }
        return time - created < 14 * 24 * 60 * 60
    }
}
