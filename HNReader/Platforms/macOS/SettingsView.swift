import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            appHeader

            storySettings

            project

            credits

            Text(AppInfo.versionDescription)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var appHeader: some View {
        VStack(spacing: 14) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("HNReader")
                    .font(.system(size: 20, weight: .semibold))

                Text("Hacker News for macOS")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    private var storySettings: some View {
        @Bindable var appState = appState

        return VStack(alignment: .leading, spacing: 10) {
            Text("Story lists and details")
                .font(.system(size: 12, weight: .semibold))

            VStack(alignment: .leading, spacing: 12) {
                Toggle("Show submitter’s username", isOn: $appState.showsStoryUsername)
                Toggle("Show points", isOn: $appState.showsStoryPoints)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
    }

    private var project: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Project")
                .font(.system(size: 12, weight: .semibold))

            Link(destination: AppInfo.repositoryURL) {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("GitHub repository")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)

                        Text("mattrighetti/HNReaderApp")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 10)
                )
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .help("Open the HNReader repository on GitHub")
        }
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Credits")
                .font(.system(size: 12, weight: .semibold))

            VStack(spacing: 12) {
                HStack {
                    Text("Created by")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Link("Mattia Righetti", destination: AppInfo.authorURL)
                        .clickableCursor()
                }

                HStack {
                    Text("News and discussions")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Link("Hacker News", destination: AppInfo.hackerNewsURL)
                        .clickableCursor()
                }

                HStack {
                    Text("License")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("MIT or Apache 2.0")
                }
            }
            .font(.system(size: 11))
            .padding(14)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 10)
            )
        }
    }
}

#if DEBUG
    #Preview("Settings · System") {
        SettingsView()
            .environment(PreviewData.appState())
    }

    #Preview("Settings · Light") {
        SettingsView()
            .environment(PreviewData.appState())
            .preferredColorScheme(.light)
    }

    #Preview("Settings · Dark") {
        SettingsView()
            .environment(PreviewData.appState())
            .preferredColorScheme(.dark)
    }
#endif
