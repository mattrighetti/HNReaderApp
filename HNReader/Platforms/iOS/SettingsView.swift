import SwiftUI
import UIKit

private enum AppIconChoice: String, CaseIterable, Identifiable {
    case orange = "Orange"
    case plum = "Plum"
    case midnight = "Midnight"
    case forest = "Forest"

    var id: String { rawValue }
    var alternateName: String? { self == .orange ? nil : "AppIcon\(rawValue)" }
    var previewName: String { "IconPreview\(rawValue)" }
}

private extension AppState.Appearance {
    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .white: "White"
        case .black: "Black"
        case .charcoal: "Charcoal"
        }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var selectedName = UIApplication.shared.alternateIconName

    var body: some View {
        @Bindable var appState = appState

        NavigationStack {
            Form {
                Section("Story lists and details") {
                    Toggle("Show submitter’s username", isOn: $appState.showsStoryUsername)
                    Toggle("Show points", isOn: $appState.showsStoryPoints)
                }
                .listRowBackground(appState.appearance.panelBackground)

                Section("Appearance") {
                    Picker("Appearance", selection: $appState.appearance) {
                        ForEach(AppState.Appearance.allCases, id: \.self) { choice in
                            appearanceOption(choice)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                }
                .listRowBackground(appState.appearance.panelBackground)

                Section {
                    NavigationLink {
                        AppIconSettingsView()
                    } label: {
                        HStack(spacing: 16) {
                            Image(currentIcon.previewName)
                                .resizable()
                                .frame(width: 40, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .accessibilityHidden(true)

                            LabeledContent("App icon", value: currentIcon.rawValue)
                        }
                    }
                } header: {
                    Text("App icon")
                } footer: {
                    Text("Choose how HNReader looks on your Home Screen.")
                }
                .listRowBackground(appState.appearance.panelBackground)

                Section {
                    Link("GitHub repository", destination: AppInfo.repositoryURL)
                    LabeledContent("Version", value: AppInfo.versionDescription)
                } header: {
                    Text("About")
                }
                .listRowBackground(appState.appearance.panelBackground)
            }
            .readerFormBackground(appState.appearance)
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onAppear { selectedName = UIApplication.shared.alternateIconName }
        }
        .preferredColorScheme(appState.appearance.colorScheme)
    }

    private func appearanceOption(_ choice: AppState.Appearance) -> some View {
        HStack(spacing: 12) {
            Group {
                if choice == .system {
                    HStack(spacing: 0) {
                        Color.white
                        Color.black
                    }
                } else {
                    Text("Aa")
                        .font(.storyTitle(size: 17))
                        .foregroundStyle(choice == .white ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(choice.background)
                }
            }
            .frame(width: 44, height: 32)
            .clipShape(.rect(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(.primary.opacity(0.18))
            }
            .accessibilityHidden(true)

            Text(choice.title)
        }
        .tag(choice)
    }

    private var currentIcon: AppIconChoice {
        AppIconChoice.allCases.first { $0.alternateName == selectedName } ?? .orange
    }
}

private struct AppIconSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedName = UIApplication.shared.alternateIconName
    @State private var pendingChoice: AppIconChoice?
    @State private var iconError: String?

    var body: some View {
        Form {
            Section {
                ForEach(AppIconChoice.allCases) { icon in
                    Button {
                        Task { await select(icon) }
                    } label: {
                        HStack(spacing: 16) {
                            Image(icon.previewName)
                                .resizable()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 13))
                                .accessibilityHidden(true)

                            Text(icon.rawValue)
                                .foregroundStyle(.primary)

                            Spacer()

                            if pendingChoice == icon {
                                ProgressView()
                            } else if selectedName == icon.alternateName {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .disabled(pendingChoice != nil || !UIApplication.shared.supportsAlternateIcons)
                    .accessibilityLabel("\(icon.rawValue) app icon")
                    .accessibilityAddTraits(selectedName == icon.alternateName ? .isSelected : [])
                }
            } footer: {
                Text(
                    UIApplication.shared.supportsAlternateIcons
                        ? "Choose how HNReader looks on your Home Screen."
                        : "Changing the app icon isn’t available on this device."
                )
            }
            .listRowBackground(appState.appearance.panelBackground)
        }
        .readerFormBackground(appState.appearance)
        .navigationTitle("App icon")
        .onAppear { selectedName = UIApplication.shared.alternateIconName }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                selectedName = UIApplication.shared.alternateIconName
            }
        }
        .alert(
            "Couldn’t change app icon",
            isPresented: Binding(
                get: { iconError != nil },
                set: { if !$0 { iconError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { iconError = nil }
        } message: {
            Text(iconError ?? "Please try again.")
        }
    }

    @MainActor
    private func select(_ icon: AppIconChoice) async {
        guard pendingChoice == nil,
              UIApplication.shared.supportsAlternateIcons,
              selectedName != icon.alternateName
        else { return }

        pendingChoice = icon
        defer { pendingChoice = nil }

        do {
            try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            selectedName = UIApplication.shared.alternateIconName
        } catch {
            iconError = error.localizedDescription
        }
    }
}
