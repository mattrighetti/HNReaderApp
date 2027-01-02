//
//  ConditionalRedactedModifier.swift
//  HNReader
//
//  Created by Mattia Righetti on 04/11/23.
//

import SwiftUI

struct ConditionalRedactedModifier: ViewModifier {
    var isRedacted: Bool

    func body(content: Content) -> some View {
        if isRedacted {
            content.redacted(reason: .placeholder)
        } else {
            content
        }
    }
}

#Preview("Loading placeholders") {
    VStack(alignment: .leading, spacing: 16) {
        Text("A story ready to read")
            .redactIfNull("Loaded")

        Text("A story still loading")
            .redactIfNull(String?.none)
    }
    .padding(24)
}
