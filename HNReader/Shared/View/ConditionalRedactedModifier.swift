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

extension View {
    func redactIfNull(_ obj: Any?) -> some View {
        switch obj {
        case .none:
            return modifier(ConditionalRedactedModifier(isRedacted: true))
        case .some:
            return modifier(ConditionalRedactedModifier(isRedacted: false))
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
