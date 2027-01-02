<p align="center">
    <img src="HNReader/Assets.xcassets/AppLogo.imageset/AppLogo.png" height="180" alt="HNReader icon" style="border-radius: 24px;">
</p>

# HNReaderApp
This is the public repository for HNReader, a native Hacker News reader for iOS and macOS.

On both platforms, open **Settings → Story lists and details** to hide the
submitter’s username, the story’s points, or both. Comment authors and counts
stay visible.

You can report any issue and suggest/request new features in the [issue](https://github.com/mattrighetti/HNReaderApp/issues) section, you can also use the [discussions](https://github.com/mattrighetti/HNReaderApp/discussions) section to chat with others and me about the application.

The application is still in beta for the moment and needs optimizations. When the time come I will release it to AppStore and on `brew`.

<p align="center">
<a href="https://apps.apple.com/it/app/hnews-reader/id1572480416?l=en&mt=12">
<img src="resources/appstore.png" height="50px" style="border-radius: 24px;" />
</a>
</p>

## iOS reader

<p align="center">
<img src="resources/app-store/ios/redesign/upload/search-results/hnreader-search-3840x2560.png" style="border-radius: 24px;">
</p>

The iOS app targets iOS 18 or later and supports iPhone and iPad. Run the
`HNReader iOS` scheme on an iOS device or simulator.

- Browse feeds with search, unread filtering, pull-to-refresh, and automatic pagination.
- In **Settings → Appearance**, choose **System** (the default) to follow your device,
  or keep the reader **White**, **Black**, or **Charcoal**. Your choice is saved on this device.
  Charcoal uses a dark gray background with lighter panels. It applies to the reader,
  settings, account, and comment image editor. iOS draws navigation controls, menus,
  alerts, and share sheets in the matching light or dark style. Exported images use
  the background you select in the editor.
- Read discussions, expand replies, and open author profiles and their comments.
- Save stories and comments for later. Choose which linked articles to
  download for offline reading. Saved comments include a local snapshot.
- Long-press a comment and choose **Share as Image…** to preview a PNG with
  background presets, optional username and article title, and an
  optional HNReader watermark. Share it through the system share sheet. Comments too long
  for one image can still be shared as links.
- Choose an orange, plum, midnight, or forest app icon in Settings.

To open Hacker News links from the iOS share sheet, create a shortcut with
HNReader’s **Open in HNReader** action. Turn on **Show in Share Sheet** in the
shortcut’s details, set it to receive **URLs**, and pass **Shortcut Input** to
the action’s **Hacker News URL** field. Choose that shortcut when sharing a
Hacker News story or comment link to open its discussion in HNReader.

Both apps are version 2.8.0. Views own their presentation and loading state;
shared services return complete pages, while `HNClient/FeedRepository.swift`
retains the feed cache. Saved items and read status live in the shared `AppState` store.

### Reading saved articles offline

Offline web pages, text, and the space around PDF pages use your reader appearance.
PDF pages keep their original colors so diagrams and other content look as the author intended.

Save a story, then tap the down arrow in the story toolbar to download
the article. A spinner appears in the toolbar during the download. Once it's
ready, a down arrow appears beside the bookmark in story lists.
To read the copy, tap the checkmark in the story toolbar and choose
**Read Offline**.

Choose **Delete Download** from the same menu to free up space and keep
the bookmark. Removing the bookmark also deletes its download.

If a download fails, tap the red exclamation mark to see why. **Retry
Download** appears for temporary problems such as a lost connection.
Only completed copies survive a relaunch. If the app closes during a
download, tap the down arrow to start again. Your bookmarks stay in **Saved**.

HNReader saves simplified HTML and plain text up to 4 MB, and unencrypted
PDFs up to 12 MB. These limits also apply after decompression. For HTML,
HNReader gives up to eight images (1 MB each) three seconds in total to
download. Missing or slow images are replaced by their alt text when available.

Pages that require JavaScript, a login, or a subscription may be incomplete
or unavailable. If HNReader detects a sign-in or subscription prompt, or
finds no readable text, use the browser button in the story toolbar.
Discussions and external links still need a connection.

### App preview

<p align="center">
    <img src="resources/app-store/ios/redesign/upload/iphone-large/01-a-better-read.png" width="31%" alt="HNReader feed" style="border-radius: 24px;">
    <img src="resources/app-store/ios/redesign/upload/iphone-large/02-follow-the-conversation.png" width="31%" alt="HNReader discussion" style="border-radius: 24px;">
    <img src="resources/app-store/ios/redesign/upload/iphone-large/05-light-and-dark.png" width="31%" alt="HNReader appearance options" style="border-radius: 24px;">
</p>

## Modern macOS reader

The app targets macOS 26.6 or later and uses a native three-column SwiftUI interface:

- Top, Latest, Best, Ask HN, Show HN, and Jobs feeds.
- In-app discussions with curved thread connectors, collapsible comments, author avatars,
  original-poster badges, selectable text, sharing, and replies loaded on demand.
  Floating up/down controls jump between top-level threads, skipping nested replies.
- Saved stories and read status persisted locally across launches.
- Search by title, author, or domain within the loaded feed or saved stories.
- Unread filtering, automatic pagination, and loading/error/retry states.
- Native sharing, article links, and appearance that follows macOS.

Open `HNReader.xcodeproj` in Xcode and run the `HNReader` scheme.
Use **⌘R** to refresh a feed and **⌘D** to save or unsave the selected story.
Articles open in your default browser. Saved story metadata is available offline;
discussions require a connection. Bookmarks and read status are stored on this Mac.

### macOS marketing preview

<p align="center">
    <img src="resources/marketing/hnreader-macos-marketing.png" alt="HNReader for Mac marketing composition" style="border-radius: 24px;">
</p>

Feed data comes from the official Hacker News Firebase REST API. The app loads
30 stories per page, with at most eight item requests in flight. A page appears
only when every request has finished, preserving ranking without individual row
insertions. Scrolling to the bottom automatically requests the next 30 stories.
Failed pages leave the existing list intact and can be retried.

Visited sections retain their loaded pages for one minute. A shared `NSCache` in
`HNClient/ItemCache.swift` reuses story and comment metadata for two minutes and
allows eviction under memory pressure. Networking lives in `HNClient/NewsService.swift`.
**⌘R** requests fresh IDs and first-page metadata.

## Previews

Every visible screen and component has named SwiftUI Canvas previews. Open a view
file and enable **Editor → Canvas** to switch between light/dark and relevant
loading, empty, and error states. Shared fixtures live in
`HNReader/Preview Content/PreviewData.swift`; previews do not fetch live data or
use the app’s saved preferences.

See the [Canvas preview index](resources/previews/README.md) for the available
screens and states.

To run the deterministic tests without live API requests:

```sh
xcodebuild -project HNReader.xcodeproj -scheme HNReader \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
```

The `HNReader iOS` scheme also includes renderer and UI tests for comment image
sharing. Run the scheme’s tests on an installed iPhone or iPad simulator. UI tests
use local fixtures and isolated saved-item state.

## License
[MIT](LICENSE) or [APACHE 2.0](LICENSE)
