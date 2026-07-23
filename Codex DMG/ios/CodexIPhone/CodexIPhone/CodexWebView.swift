import Foundation
import AVFoundation
import AudioToolbox
import Contacts
import ContactsUI
import CoreBluetooth
import CoreLocation
import CoreMotion
import Darwin
import EventKit
import LocalAuthentication
import MediaPlayer
import Network
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import VisionKit
import WebKit

enum WebLoadState: Equatable {
    case loading
    case loaded
    case failed(String)

    var isBlocking: Bool {
        switch self {
        case .loaded:
            return false
        case .loading, .failed:
            return true
        }
    }

    var title: String {
        switch self {
        case .loading:
            return "Connecting to iPhone Pro"
        case .loaded:
            return "Connected"
        case .failed:
            return "Connection failed"
        }
    }

    var symbolName: String {
        switch self {
        case .loading:
            return "antenna.radiowaves.left.and.right"
        case .loaded:
            return "checkmark.circle.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .loading:
            return .blue
        case .loaded:
            return .green
        case .failed:
            return .orange
        }
    }

    func message(for endpoint: URL) -> String {
        switch self {
        case .loading:
            return endpoint.absoluteString
        case .loaded:
            return endpoint.host ?? endpoint.absoluteString
        case let .failed(reason):
            return reason
        }
    }
}

struct CodexWebView: UIViewRepresentable {
    let url: URL
    let reloadID: UUID
    let sharedFileURL: URL?
    let sharedFileID: UUID
    @Binding var loadState: WebLoadState

    func makeCoordinator() -> Coordinator {
        Coordinator(loadState: $loadState, reloadID: reloadID, sharedFileID: sharedFileID)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.dataDetectorTypes = []
        configuration.websiteDataStore = .default()
        configuration.userContentController.add(context.coordinator, name: "codexFileBridge")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.webView = webView
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.contentInset = .zero
        webView.scrollView.scrollIndicatorInsets = .zero
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.delaysContentTouches = false
        if #available(iOS 13.0, *) {
            webView.overrideUserInterfaceStyle = .dark
        }
        context.coordinator.requestedURL = url
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.loadState = $loadState
        context.coordinator.webView = webView
        let needsReload = context.coordinator.reloadID != reloadID
        context.coordinator.reloadID = reloadID
        let endpointChanged = context.coordinator.requestedURL != url
        if needsReload || endpointChanged {
            context.coordinator.requestedURL = url
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        }
        let sharedFileChanged = context.coordinator.sharedFileID != sharedFileID
        if sharedFileChanged {
            context.coordinator.sharedFileID = sharedFileID
            if let sharedFileURL {
                context.coordinator.importSharedFile(sharedFileURL)
            }
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "codexFileBridge")
        coordinator.webView = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate, CLLocationManagerDelegate, CNContactPickerDelegate, AVAudioRecorderDelegate, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate, VNDocumentCameraViewControllerDelegate, UNUserNotificationCenterDelegate, CBCentralManagerDelegate {
        var loadState: Binding<WebLoadState>
        var reloadID: UUID
        var sharedFileID: UUID
        var requestedURL: URL?
        weak var webView: WKWebView?
        private var pickerActive = false
        private var uploadToken = ""
        private var uploadEndpoint = "/api/iphone/files"
        private var uploadMode = "files"
        private var locationManager: CLLocationManager?
        private var pendingLocationEndpoint = "/api/iphone/files"
        private var audioRecorder: AVAudioRecorder?
        private var audioPlayer: AVAudioPlayer?
        private var audioPlaybackCleanupURL: URL?
        private var speechSynthesizer = AVSpeechSynthesizer()
        private var speechEndpoint = "/api/iphone/files"
        private var speechPayload: [String: Any] = [:]
        private var motionManager: CMMotionManager?
        private let motionQueue = OperationQueue()
        private var bluetoothCentralManager: CBCentralManager?
        private var bluetoothScanEndpoint = "/api/iphone/files"
        private var bluetoothScanDuration: TimeInterval = 8
        private var bluetoothScanStartedAt: Date?
        private var bluetoothScanToken: UUID?
        private var bluetoothDiscoveries: [UUID: [String: Any]] = [:]
        private let eventStore = EKEventStore()
        private var originalBrightness: CGFloat?
        private var activeGrantedSelectionURLs: [String: URL] = [:]
        private static let tokenDefaultsKey = "CodexIPhonePairingToken"
        private static let cacheDefaultsKey = "CodexIPhoneCachedSelections"
        private static let cacheDirectoryName = "CodexFileCache"
        private static let maxCachedSelectionCount = 20
        private static let externalFileDownloadTimeout: TimeInterval = 20
        private static let externalFileDownloadPollInterval: TimeInterval = 0.25
        private static let maxPhotoExportAssets = 50

        private struct DirectoryFile {
            let url: URL
            let relativePath: String
        }

        private struct CachedSelection: Codable {
            let id: String
            let displayName: String
            let mode: String
            let relativePath: String
            let originalPath: String?
            let bookmarkData: Data?
            let cachedAt: String
        }

        private struct UploadWarning {
            let path: String
            let reason: String

            var dictionary: [String: String] {
                [
                    "path": path,
                    "reason": reason
                ]
            }
        }

        private struct HostDownloadedFile {
            let fileURL: URL
            let cleanupURL: URL
            let filename: String
            let sourcePath: String
            let archived: Bool
            let byteCount: Int
        }

        init(loadState: Binding<WebLoadState>, reloadID: UUID, sharedFileID: UUID) {
            self.loadState = loadState
            self.reloadID = reloadID
            self.sharedFileID = sharedFileID
            super.init()
            UNUserNotificationCenter.current().delegate = self
            speechSynthesizer.delegate = self
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            loadState.wrappedValue = .loading
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loadState.wrappedValue = .loaded
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            guard !error.isWebKitCancellation else {
                return
            }
            loadState.wrappedValue = .failed(error.localizedDescription)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard !error.isWebKitCancellation else {
                return
            }
            loadState.wrappedValue = .failed(error.localizedDescription)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }

            if navigationAction.targetFrame == nil {
                if canLoadInCodexWebView(url) {
                    webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
                } else {
                    openExternally(url)
                }
                decisionHandler(.cancel)
                return
            }

            if canLoadInCodexWebView(url) {
                decisionHandler(.allow)
                return
            }

            openExternally(url)
            decisionHandler(.cancel)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard navigationAction.targetFrame == nil,
                  let url = navigationAction.request.url else {
                return nil
            }
            if canLoadInCodexWebView(url) {
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
            } else {
                openExternally(url)
            }
            return nil
        }

        private func canLoadInCodexWebView(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased() else {
                return true
            }
            if scheme != "http" && scheme != "https" {
                return false
            }
            guard let host = url.host?.lowercased() else {
                return false
            }
            let requestedHost = requestedURL?.host?.lowercased()
            let currentHost = webView?.url?.host?.lowercased()
            let fallbackHosts = AppConfig.fallbackEndpoints.compactMap { $0.host?.lowercased() }
            return host == AppConfig.primaryEndpoint.host?.lowercased()
                || host == requestedHost
                || host == currentHost
                || fallbackHosts.contains(host)
                || host == "iphone.pro.local"
                || host.hasSuffix(".iphone.pro.local")
        }

        private func openExternally(_ url: URL) {
            DispatchQueue.main.async {
                UIApplication.shared.open(url)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "codexFileBridge",
                  let body = message.body as? [String: Any] else {
                return
            }
            let action = String(describing: body["action"] ?? "")
            if action == "sync-token" {
                storeUploadToken(String(describing: body["token"] ?? ""))
                return
            }
            if action == "upload-cache" {
                storeUploadToken(String(describing: body["token"] ?? ""))
                uploadCachedSelections(endpoint: String(describing: body["endpoint"] ?? "/api/iphone/files"))
                return
            }
            if action == "phone-surface" {
                storeUploadToken(String(describing: body["token"] ?? ""))
                let endpoint = String(describing: body["endpoint"] ?? "/api/iphone/files")
                let surface = String(describing: body["surface"] ?? "")
                let payload = body["payload"] as? [String: Any] ?? [:]
                handlePhoneSurface(surface, endpoint: endpoint, payload: payload)
                return
            }
            guard action == "pick" else {
                return
            }
            storeUploadToken(String(describing: body["token"] ?? ""))
            uploadEndpoint = String(describing: body["endpoint"] ?? "/api/iphone/files")
            uploadMode = String(describing: body["mode"] ?? "files")
            presentPicker(mode: uploadMode)
        }

        private func handlePhoneSurface(_ surface: String, endpoint: String, payload: [String: Any] = [:]) {
            uploadEndpoint = endpoint
            switch surface {
            case "camera":
                presentCameraCapture(endpoint: endpoint)
            case "video":
                presentVideoCapture(endpoint: endpoint)
            case "document-scan":
                presentDocumentScanner(endpoint: endpoint)
            case "photos":
                presentPhotoLibrary(endpoint: endpoint)
            case "photos-library":
                uploadPhotoLibraryCatalog(endpoint: endpoint)
            case "photos-export":
                exportPhotoAssets(endpoint: endpoint, payload: payload)
            case "update-photos":
                updatePhotoAssets(endpoint: endpoint, payload: payload)
            case "delete-photos":
                deletePhotoAssets(endpoint: endpoint, payload: payload)
            case "create-photo-album":
                createPhotoAlbum(endpoint: endpoint, payload: payload)
            case "update-photo-album":
                updatePhotoAlbum(endpoint: endpoint, payload: payload)
            case "delete-photo-album":
                deletePhotoAlbums(endpoint: endpoint, payload: payload)
            case "add-photos-to-album":
                changePhotoAlbumMembership(endpoint: endpoint, payload: payload, adding: true)
            case "remove-photos-from-album":
                changePhotoAlbumMembership(endpoint: endpoint, payload: payload, adding: false)
            case "clipboard":
                uploadClipboard(endpoint: endpoint)
            case "set-clipboard":
                setClipboardFromHost(endpoint: endpoint, payload: payload)
            case "set-clipboard-url":
                setClipboardURLFromHost(endpoint: endpoint, payload: payload)
            case "set-clipboard-file":
                setClipboardFileFromHost(endpoint: endpoint, payload: payload)
            case "export-file":
                presentHostExport(endpoint: endpoint, payload: payload)
            case "open-url":
                openHostURL(endpoint: endpoint, payload: payload)
            case "run-shortcut":
                runShortcut(endpoint: endpoint, payload: payload)
            case "share-text":
                presentTextShare(endpoint: endpoint, payload: payload)
            case "dial-phone":
                openPhoneDialer(endpoint: endpoint, payload: payload)
            case "compose-sms":
                composeSMS(endpoint: endpoint, payload: payload)
            case "compose-email":
                composeEmail(endpoint: endpoint, payload: payload)
            case "authenticate-owner":
                authenticateDeviceOwner(endpoint: endpoint, payload: payload)
            case "open-settings":
                openAppSettings(endpoint: endpoint, payload: payload)
            case "notify":
                postLocalNotification(endpoint: endpoint, payload: payload)
            case "vibrate":
                runHapticCommand(endpoint: endpoint, payload: payload)
            case "speak-text":
                speakHostText(endpoint: endpoint, payload: payload)
            case "play-audio":
                playHostAudio(endpoint: endpoint, payload: payload)
            case "media-library":
                uploadMediaLibraryCatalog(endpoint: endpoint)
            case "play-media-item":
                playMediaItem(endpoint: endpoint, payload: payload)
            case "media-control":
                runMediaControl(endpoint: endpoint, payload: payload)
            case "bluetooth-scan":
                scanBluetooth(endpoint: endpoint, payload: payload)
            case "screen-snapshot":
                captureScreenSnapshot(endpoint: endpoint, payload: payload)
            case "webview-reload":
                reloadWebView(endpoint: endpoint, payload: payload)
            case "webview-navigate":
                navigateWebView(endpoint: endpoint, payload: payload)
            case "webview-evaluate":
                evaluateWebViewJavaScript(endpoint: endpoint, payload: payload)
            case "fetch-url":
                fetchURLFromPhone(endpoint: endpoint, payload: payload)
            case "http-request":
                performHTTPURLRequestFromPhone(endpoint: endpoint, payload: payload)
            case "network-probe":
                runNetworkProbe(endpoint: endpoint, payload: payload)
            case "local-network-scan":
                runLocalNetworkScan(endpoint: endpoint, payload: payload)
            case "save-file":
                saveHostFileToDocuments(endpoint: endpoint, payload: payload)
            case "app-documents-list":
                uploadAppDocumentsList(endpoint: endpoint)
            case "app-documents-export":
                exportAppDocuments(endpoint: endpoint, payload: payload)
            case "app-documents-delete":
                deleteAppDocuments(endpoint: endpoint, payload: payload)
            case "granted-files-list":
                uploadGrantedFilesList(endpoint: endpoint, payload: payload)
            case "granted-files-resync":
                uploadCachedSelections(endpoint: endpoint)
            case "granted-files-clear":
                clearGrantedFileSelections(endpoint: endpoint)
            case "granted-files-save":
                saveHostFileToGrantedSelection(endpoint: endpoint, payload: payload)
            case "granted-files-export":
                exportGrantedPaths(endpoint: endpoint, payload: payload)
            case "granted-files-write-text":
                writeTextToGrantedPath(endpoint: endpoint, payload: payload, append: false)
            case "granted-files-append-text":
                writeTextToGrantedPath(endpoint: endpoint, payload: payload, append: true)
            case "granted-files-mkdir":
                createGrantedDirectories(endpoint: endpoint, payload: payload)
            case "granted-files-delete":
                deleteGrantedPaths(endpoint: endpoint, payload: payload)
            case "granted-files-move":
                moveGrantedPath(endpoint: endpoint, payload: payload)
            case "save-media":
                saveHostMediaToPhotos(endpoint: endpoint, payload: payload)
            case "device-profile":
                uploadDeviceProfile(endpoint: endpoint)
            case "location":
                uploadLocationSnapshot(endpoint: endpoint)
            case "contacts":
                presentContactPicker(endpoint: endpoint)
            case "contacts-all":
                uploadAllContacts(endpoint: endpoint)
            case "add-contact":
                addContact(endpoint: endpoint, payload: payload)
            case "update-contact":
                updateContact(endpoint: endpoint, payload: payload)
            case "delete-contact":
                deleteContacts(endpoint: endpoint, payload: payload)
            case "microphone":
                captureMicrophone(endpoint: endpoint)
            case "sensors":
                uploadSensorSnapshot(endpoint: endpoint)
            case "calendar":
                uploadCalendarSnapshot(endpoint: endpoint)
            case "reminders":
                uploadRemindersSnapshot(endpoint: endpoint)
            case "add-calendar-event":
                addCalendarEvent(endpoint: endpoint, payload: payload)
            case "add-reminder":
                addReminder(endpoint: endpoint, payload: payload)
            case "update-calendar-event":
                updateCalendarEvent(endpoint: endpoint, payload: payload)
            case "delete-calendar-event":
                deleteCalendarEvents(endpoint: endpoint, payload: payload)
            case "update-reminder":
                updateReminder(endpoint: endpoint, payload: payload)
            case "delete-reminder":
                deleteReminders(endpoint: endpoint, payload: payload)
            case "torch-toggle":
                toggleTorch(endpoint: endpoint)
            case "keep-awake-toggle":
                toggleKeepAwake(endpoint: endpoint)
            case "brightness-toggle":
                toggleBrightness(endpoint: endpoint)
            default:
                finishUpload(["error": "Unknown native phone surface: \(surface)"])
            }
        }

        func importSharedFile(_ url: URL) {
            let token = storedUploadToken()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    return
                }
                self.upload(selectedURLs: [url], token: token, endpoint: "/api/iphone/files", mode: "open-in")
            }
        }

        private func storeUploadToken(_ token: String) {
            uploadToken = token
            if token.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.tokenDefaultsKey)
            } else {
                UserDefaults.standard.set(token, forKey: Self.tokenDefaultsKey)
            }
        }

        private func storedUploadToken() -> String {
            if !uploadToken.isEmpty {
                return uploadToken
            }
            return UserDefaults.standard.string(forKey: Self.tokenDefaultsKey) ?? ""
        }

        private func presentPicker(mode: String) {
            guard !pickerActive else {
                finishUpload(["error": "A file picker is already open."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the file picker."])
                return
            }

            pickerActive = true
            let contentTypes: [UTType] = mode == "folder" ? [.folder] : [.item]
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: false)
            picker.delegate = self
            picker.allowsMultipleSelection = true
            presenter.present(picker, animated: true)
        }

        private func presentCameraCapture(endpoint: String) {
            guard !pickerActive else {
                finishUpload(["error": "A picker is already open."])
                return
            }
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                finishUpload(["error": "Camera is not available on this device."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the camera."])
                return
            }

            pickerActive = true
            uploadEndpoint = endpoint
            uploadMode = "camera"
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.mediaTypes = [UTType.image.identifier]
            picker.cameraCaptureMode = .photo
            picker.delegate = self
            presenter.present(picker, animated: true)
        }

        private func presentVideoCapture(endpoint: String) {
            guard !pickerActive else {
                finishUpload(["error": "A picker is already open."])
                return
            }
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                finishUpload(["error": "Camera is not available on this device."])
                return
            }
            guard let mediaTypes = UIImagePickerController.availableMediaTypes(for: .camera),
                  mediaTypes.contains(UTType.movie.identifier) else {
                finishUpload(["error": "Video capture is not available on this device."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the video camera."])
                return
            }

            pickerActive = true
            uploadEndpoint = endpoint
            uploadMode = "video"
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.mediaTypes = [UTType.movie.identifier]
            picker.cameraCaptureMode = .video
            picker.videoMaximumDuration = 20
            picker.videoQuality = .typeHigh
            picker.delegate = self
            presenter.present(picker, animated: true)
        }

        private func presentDocumentScanner(endpoint: String) {
            guard !pickerActive else {
                finishUpload(["error": "A picker is already open."])
                return
            }
            guard VNDocumentCameraViewController.isSupported else {
                finishUpload(["error": "Document scanner is not available on this device."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the document scanner."])
                return
            }

            pickerActive = true
            uploadEndpoint = endpoint
            uploadMode = "document-scan"
            let scanner = VNDocumentCameraViewController()
            scanner.delegate = self
            presenter.present(scanner, animated: true)
        }

        private func presentPhotoLibrary(endpoint: String) {
            guard !pickerActive else {
                finishUpload(["error": "A picker is already open."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the photo library."])
                return
            }

            pickerActive = true
            uploadEndpoint = endpoint
            uploadMode = "photo-library"
            var configuration = PHPickerConfiguration(photoLibrary: .shared())
            configuration.filter = .any(of: [.images, .videos])
            configuration.selectionLimit = 0
            configuration.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = self
            presenter.present(picker, animated: true)
        }

        private func uploadPhotoLibraryCatalog(endpoint: String) {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let payload = self.photoLibraryCatalogPayload(authorizationStatus: status)
                        let fileURL = try self.writeTemporaryJSON(payload, prefix: "photo-library-catalog")
                        self.upload(
                            selectedURLs: [fileURL],
                            token: self.storedUploadToken(),
                            endpoint: endpoint,
                            mode: "photos-library",
                            cleanupURLs: [fileURL]
                        )
                    } catch {
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func photoLibraryCatalogPayload(authorizationStatus: PHAuthorizationStatus) -> [String: Any] {
            let options = PHFetchOptions()
            options.includeHiddenAssets = true
            options.includeAllBurstAssets = true
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let assets = PHAsset.fetchAssets(with: options)
            var assetRows: [[String: Any]] = []
            assetRows.reserveCapacity(assets.count)
            assets.enumerateObjects { [weak self] asset, _, _ in
                guard let self else {
                    return
                }
                assetRows.append(self.photoAssetPayload(asset))
            }
            let albums = photoAlbumPayloads()
            return [
                "control": "photos-library",
                "captured_at": ISO8601DateFormatter().string(from: Date()),
                "authorization": photoAuthorizationStatusName(authorizationStatus),
                "asset_count": assets.count,
                "album_count": albums.count,
                "assets": assetRows,
                "albums": albums
            ]
        }

        private func photoAssetPayload(_ asset: PHAsset) -> [String: Any] {
            var payload: [String: Any] = [
                "local_identifier": asset.localIdentifier,
                "media_type": photoMediaTypeName(asset.mediaType),
                "media_type_raw": asset.mediaType.rawValue,
                "media_subtypes_raw": asset.mediaSubtypes.rawValue,
                "source_type_raw": asset.sourceType.rawValue,
                "source_types": photoSourceTypeNames(asset.sourceType),
                "pixel_width": asset.pixelWidth,
                "pixel_height": asset.pixelHeight,
                "duration_seconds": asset.duration,
                "creation_date": isoString(asset.creationDate),
                "modification_date": isoString(asset.modificationDate),
                "is_favorite": asset.isFavorite,
                "is_hidden": asset.isHidden,
                "burst_identifier": asset.burstIdentifier ?? "",
                "burst_selection_types_raw": asset.burstSelectionTypes.rawValue,
                "represents_burst": asset.representsBurst,
                "resources": PHAssetResource.assetResources(for: asset).map { photoAssetResourcePayload($0) }
            ]
            if let location = asset.location {
                payload["location"] = [
                    "latitude": location.coordinate.latitude,
                    "longitude": location.coordinate.longitude,
                    "horizontal_meters": location.horizontalAccuracy,
                    "vertical_meters": location.verticalAccuracy,
                    "altitude_meters": location.altitude,
                    "timestamp": isoString(location.timestamp)
                ]
            }
            return payload
        }

        private func photoAssetResourcePayload(_ resource: PHAssetResource) -> [String: Any] {
            [
                "type": photoAssetResourceTypeName(resource.type),
                "type_raw": resource.type.rawValue,
                "original_filename": resource.originalFilename,
                "uniform_type_identifier": resource.uniformTypeIdentifier
            ]
        }

        private func photoAlbumPayloads() -> [[String: Any]] {
            var rows: [[String: Any]] = []
            let smartAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
            smartAlbums.enumerateObjects { [weak self] collection, _, _ in
                guard let self else {
                    return
                }
                rows.append(self.photoAlbumPayload(collection))
            }
            let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            userAlbums.enumerateObjects { [weak self] collection, _, _ in
                guard let self else {
                    return
                }
                rows.append(self.photoAlbumPayload(collection))
            }
            return rows
        }

        private func photoAlbumPayload(_ collection: PHAssetCollection) -> [String: Any] {
            let options = PHFetchOptions()
            options.includeHiddenAssets = true
            let assets = PHAsset.fetchAssets(in: collection, options: options)
            return [
                "local_identifier": collection.localIdentifier,
                "title": collection.localizedTitle ?? "",
                "asset_count": assets.count,
                "estimated_asset_count": collection.estimatedAssetCount,
                "asset_collection_type_raw": collection.assetCollectionType.rawValue,
                "asset_collection_subtype_raw": collection.assetCollectionSubtype.rawValue,
                "start_date": isoString(collection.startDate),
                "end_date": isoString(collection.endDate)
            ]
        }

        private func photoAuthorizationStatusName(_ status: PHAuthorizationStatus) -> String {
            switch status {
            case .notDetermined:
                return "not_determined"
            case .restricted:
                return "restricted"
            case .denied:
                return "denied"
            case .authorized:
                return "authorized"
            case .limited:
                return "limited"
            @unknown default:
                return "unknown"
            }
        }

        private func photoMediaTypeName(_ type: PHAssetMediaType) -> String {
            switch type {
            case .unknown:
                return "unknown"
            case .image:
                return "image"
            case .video:
                return "video"
            case .audio:
                return "audio"
            @unknown default:
                return "unknown"
            }
        }

        private func photoSourceTypeNames(_ sourceType: PHAssetSourceType) -> [String] {
            var names: [String] = []
            if sourceType.contains(.typeUserLibrary) {
                names.append("user_library")
            }
            if sourceType.contains(.typeCloudShared) {
                names.append("cloud_shared")
            }
            if sourceType.contains(.typeiTunesSynced) {
                names.append("itunes_synced")
            }
            return names
        }

        private func photoAssetResourceTypeName(_ type: PHAssetResourceType) -> String {
            switch type {
            case .photo:
                return "photo"
            case .video:
                return "video"
            case .audio:
                return "audio"
            case .alternatePhoto:
                return "alternate_photo"
            case .fullSizePhoto:
                return "full_size_photo"
            case .fullSizeVideo:
                return "full_size_video"
            case .adjustmentData:
                return "adjustment_data"
            case .adjustmentBasePhoto:
                return "adjustment_base_photo"
            case .adjustmentBasePairedVideo:
                return "adjustment_base_paired_video"
            case .adjustmentBaseVideo:
                return "adjustment_base_video"
            case .pairedVideo:
                return "paired_video"
            case .fullSizePairedVideo:
                return "full_size_paired_video"
            case .photoProxy:
                return "photo_proxy"
            @unknown default:
                return "unknown"
            }
        }

        private func exportPhotoAssets(endpoint: String, payload: [String: Any]) {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let request = self.photoAssetExportRequest(payload)
                    let assets = self.photoAssetsForExport(assetIDs: request.assetIDs, limit: request.limit)
                    self.writeAndUploadPhotoAssetExport(
                        assets: assets,
                        requestedAssetIDs: request.assetIDs,
                        limit: request.limit,
                        mode: request.mode,
                        authorizationStatus: status,
                        endpoint: endpoint
                    )
                }
            }
        }

        private func photoAssetExportRequest(_ payload: [String: Any]) -> (assetIDs: [String], limit: Int, mode: String) {
            var assetIDs = stringListValue(payload["asset_ids"])
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["ids"])
            }
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["id"])
            }
            if assetIDs.isEmpty, let text = stringValue(payload["text"]) {
                let lowered = text.lowercased()
                if lowered.hasPrefix("latest") || Int(lowered) != nil {
                    assetIDs = []
                } else {
                    assetIDs = stringListValue(text)
                }
            }
            assetIDs = Array(assetIDs.prefix(Self.maxPhotoExportAssets))

            var limit = intValue(payload["limit"]) ?? intValue(payload["count"]) ?? 10
            if let text = stringValue(payload["text"]), assetIDs.isEmpty {
                let lowered = text.lowercased()
                if let value = Int(lowered) {
                    limit = value
                } else if lowered.hasPrefix("latest") {
                    let parts = lowered.components(separatedBy: CharacterSet(charactersIn: ":= "))
                        .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    if let value = parts.first {
                        limit = value
                    }
                }
            }
            limit = max(1, min(Self.maxPhotoExportAssets, limit))
            return (assetIDs, limit, assetIDs.isEmpty ? "latest" : "ids")
        }

        private func photoAssetsForExport(assetIDs: [String], limit: Int) -> [PHAsset] {
            var assets: [PHAsset] = []
            if !assetIDs.isEmpty {
                let result = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
                result.enumerateObjects { asset, _, _ in
                    assets.append(asset)
                }
                return Array(assets.prefix(Self.maxPhotoExportAssets))
            }
            let options = PHFetchOptions()
            options.fetchLimit = max(1, min(Self.maxPhotoExportAssets, limit))
            options.includeHiddenAssets = true
            options.includeAllBurstAssets = true
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(with: options)
            result.enumerateObjects { asset, _, _ in
                assets.append(asset)
            }
            return assets
        }

        private func photoAssetIDsFromMutationPayload(_ payload: [String: Any]) -> [String] {
            var assetIDs = stringListValue(payload["asset_ids"])
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["asset_id"])
            }
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["ids"])
            }
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["id"])
            }
            if assetIDs.isEmpty {
                assetIDs = stringListValue(payload["text"])
            }
            var result: [String] = []
            var seen = Set<String>()
            for assetID in assetIDs {
                guard !assetID.isEmpty, !seen.contains(assetID) else {
                    continue
                }
                result.append(assetID)
                seen.insert(assetID)
                if result.count >= Self.maxPhotoExportAssets {
                    break
                }
            }
            return result
        }

        private func photoAssetsForMutation(assetIDs: [String]) -> (assets: [PHAsset], missing: [String]) {
            var assets: [PHAsset] = []
            let result = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
            result.enumerateObjects { asset, _, _ in
                assets.append(asset)
            }
            let found = Set(assets.map { $0.localIdentifier })
            let missing = assetIDs.filter { !found.contains($0) }
            return (assets, missing)
        }

        private func updatePhotoAssets(endpoint: String, payload: [String: Any]) {
            let assetIDs = photoAssetIDsFromMutationPayload(payload)
            guard !assetIDs.isEmpty else {
                finishUpload(["error": "update-photos requires explicit PhotoKit local identifiers."])
                return
            }
            let fields = payload["fields"] as? [String: Any] ?? payload
            let requestedFavorite = boolValue(fields["is_favorite"]) ?? boolValue(fields["favorite"])
            let requestedHidden = boolValue(fields["is_hidden"]) ?? boolValue(fields["hidden"])
            let requestedCreationDate = stringValue(fields["creation_date"]) ?? stringValue(fields["created_at"]) ?? stringValue(fields["date"])
            let locationPayload = fields["location"] as? [String: Any] ?? [:]
            let latitude = doubleValue(locationPayload["latitude"]) ?? doubleValue(fields["latitude"]) ?? doubleValue(fields["lat"])
            let longitude = doubleValue(locationPayload["longitude"]) ?? doubleValue(fields["longitude"]) ?? doubleValue(fields["lon"]) ?? doubleValue(fields["lng"])

            guard requestedFavorite != nil || requestedHidden != nil || requestedCreationDate != nil || (latitude != nil && longitude != nil) else {
                finishUpload(["error": "update-photos requires at least one editable field."])
                return
            }

            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let selection = self.photoAssetsForMutation(assetIDs: assetIDs)
                guard !selection.assets.isEmpty else {
                    self.uploadControlStatus(
                        [
                            "control": "update-photos",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": 0,
                            "missing_asset_ids": selection.missing,
                            "error": "No requested PhotoKit assets were found."
                        ],
                        endpoint: endpoint,
                        mode: "update-photos"
                    )
                    return
                }

                let formatter = ISO8601DateFormatter()
                let creationDate = requestedCreationDate.flatMap { formatter.date(from: $0) }
                let location = latitude.flatMap { lat in
                    longitude.map { lon in
                        CLLocation(latitude: lat, longitude: lon)
                    }
                }
                var updatedFields: [String: Any] = [:]
                if let requestedFavorite {
                    updatedFields["is_favorite"] = requestedFavorite
                }
                if let requestedHidden {
                    updatedFields["is_hidden"] = requestedHidden
                }
                if let requestedCreationDate {
                    updatedFields["creation_date"] = requestedCreationDate
                }
                if let latitude, let longitude {
                    updatedFields["location"] = [
                        "latitude": latitude,
                        "longitude": longitude
                    ]
                }
                PHPhotoLibrary.shared().performChanges {
                    for asset in selection.assets {
                        let request = PHAssetChangeRequest(for: asset)
                        if let requestedFavorite {
                            request.isFavorite = requestedFavorite
                        }
                        if let requestedHidden {
                            request.isHidden = requestedHidden
                        }
                        if let creationDate {
                            request.creationDate = creationDate
                        }
                        if let location {
                            request.location = location
                        }
                    }
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": "update-photos",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": selection.assets.count,
                            "missing_asset_ids": selection.missing,
                            "updated_fields": updatedFields,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "update-photos"
                    )
                }
            }
        }

        private func deletePhotoAssets(endpoint: String, payload: [String: Any]) {
            let assetIDs = photoAssetIDsFromMutationPayload(payload)
            guard !assetIDs.isEmpty else {
                finishUpload(["error": "delete-photos requires explicit PhotoKit local identifiers."])
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let selection = self.photoAssetsForMutation(assetIDs: assetIDs)
                guard !selection.assets.isEmpty else {
                    self.uploadControlStatus(
                        [
                            "control": "delete-photos",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": 0,
                            "missing_asset_ids": selection.missing,
                            "error": "No requested PhotoKit assets were found."
                        ],
                        endpoint: endpoint,
                        mode: "delete-photos"
                    )
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(selection.assets as NSArray)
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": "delete-photos",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": selection.assets.count,
                            "missing_asset_ids": selection.missing,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "delete-photos"
                    )
                }
            }
        }

        private func photoAlbumIDsFromPayload(_ payload: [String: Any]) -> [String] {
            var albumIDs = stringListValue(payload["album_ids"])
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["album_id"])
            }
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["collection_ids"])
            }
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["collection_id"])
            }
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["ids"])
            }
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["id"])
            }
            if albumIDs.isEmpty {
                albumIDs = stringListValue(payload["text"])
            }
            var result: [String] = []
            var seen = Set<String>()
            for albumID in albumIDs {
                guard !albumID.isEmpty, !seen.contains(albumID) else {
                    continue
                }
                result.append(albumID)
                seen.insert(albumID)
                if result.count >= Self.maxPhotoExportAssets {
                    break
                }
            }
            return result
        }

        private func photoAlbumsForMutation(albumIDs: [String]) -> (albums: [PHAssetCollection], missing: [String]) {
            var albums: [PHAssetCollection] = []
            let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIDs, options: nil)
            result.enumerateObjects { collection, _, _ in
                albums.append(collection)
            }
            let found = Set(albums.map { $0.localIdentifier })
            let missing = albumIDs.filter { !found.contains($0) }
            return (albums, missing)
        }

        private func createPhotoAlbum(endpoint: String, payload: [String: Any]) {
            let title = stringValue(payload["title"]) ?? stringValue(payload["name"]) ?? stringValue(payload["text"]) ?? ""
            guard !title.isEmpty else {
                finishUpload(["error": "create-photo-album requires a title."])
                return
            }
            let assetIDs = photoAssetIDsFromMutationPayload(payload)
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let selection = self.photoAssetsForMutation(assetIDs: assetIDs)
                var placeholderID = ""
                PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                    placeholderID = request.placeholderForCreatedAssetCollection.localIdentifier
                    if !selection.assets.isEmpty {
                        request.addAssets(selection.assets as NSArray)
                    }
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": "create-photo-album",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "title": title,
                            "created_album_id": placeholderID,
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": selection.assets.count,
                            "missing_asset_ids": selection.missing,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "create-photo-album"
                    )
                }
            }
        }

        private func updatePhotoAlbum(endpoint: String, payload: [String: Any]) {
            guard let albumID = photoAlbumIDsFromPayload(payload).first else {
                finishUpload(["error": "update-photo-album requires an album identifier."])
                return
            }
            let title = stringValue(payload["title"]) ?? stringValue(payload["name"]) ?? ""
            guard !title.isEmpty else {
                finishUpload(["error": "update-photo-album requires a new title."])
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let selection = self.photoAlbumsForMutation(albumIDs: [albumID])
                guard let album = selection.albums.first else {
                    self.uploadControlStatus(
                        [
                            "control": "update-photo-album",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": false,
                            "album_id": albumID,
                            "missing_album_ids": selection.missing,
                            "error": "Requested PhotoKit album was not found."
                        ],
                        endpoint: endpoint,
                        mode: "update-photo-album"
                    )
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album)?.title = title
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": "update-photo-album",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "album_id": albumID,
                            "title": title,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "update-photo-album"
                    )
                }
            }
        }

        private func deletePhotoAlbums(endpoint: String, payload: [String: Any]) {
            let albumIDs = photoAlbumIDsFromPayload(payload)
            guard !albumIDs.isEmpty else {
                finishUpload(["error": "delete-photo-album requires explicit PhotoKit album identifiers."])
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let selection = self.photoAlbumsForMutation(albumIDs: albumIDs)
                guard !selection.albums.isEmpty else {
                    self.uploadControlStatus(
                        [
                            "control": "delete-photo-album",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": false,
                            "requested_album_ids": albumIDs,
                            "requested_album_count": albumIDs.count,
                            "matched_album_count": 0,
                            "missing_album_ids": selection.missing,
                            "error": "No requested PhotoKit albums were found."
                        ],
                        endpoint: endpoint,
                        mode: "delete-photo-album"
                    )
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest.deleteAssetCollections(selection.albums as NSArray)
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": "delete-photo-album",
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "requested_album_ids": albumIDs,
                            "requested_album_count": albumIDs.count,
                            "matched_album_count": selection.albums.count,
                            "missing_album_ids": selection.missing,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "delete-photo-album"
                    )
                }
            }
        }

        private func changePhotoAlbumMembership(endpoint: String, payload: [String: Any], adding: Bool) {
            let control = adding ? "add-photos-to-album" : "remove-photos-from-album"
            guard let albumID = photoAlbumIDsFromPayload(payload).first else {
                finishUpload(["error": "\(control) requires an album identifier."])
                return
            }
            let assetIDs = photoAssetIDsFromMutationPayload(payload)
            guard !assetIDs.isEmpty else {
                finishUpload(["error": "\(control) requires explicit PhotoKit asset identifiers."])
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
                guard let self else {
                    return
                }
                guard status == .authorized || status == .limited else {
                    self.finishUpload(
                        [
                            "error": "Photo library permission was denied or restricted.",
                            "authorization": self.photoAuthorizationStatusName(status)
                        ]
                    )
                    return
                }
                let albumSelection = self.photoAlbumsForMutation(albumIDs: [albumID])
                let assetSelection = self.photoAssetsForMutation(assetIDs: assetIDs)
                guard let album = albumSelection.albums.first else {
                    self.uploadControlStatus(
                        [
                            "control": control,
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": false,
                            "album_id": albumID,
                            "requested_asset_ids": assetIDs,
                            "matched_asset_count": assetSelection.assets.count,
                            "missing_asset_ids": assetSelection.missing,
                            "missing_album_ids": albumSelection.missing,
                            "error": "Requested PhotoKit album was not found."
                        ],
                        endpoint: endpoint,
                        mode: control
                    )
                    return
                }
                guard !assetSelection.assets.isEmpty else {
                    self.uploadControlStatus(
                        [
                            "control": control,
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": false,
                            "album_id": albumID,
                            "requested_asset_ids": assetIDs,
                            "matched_asset_count": 0,
                            "missing_asset_ids": assetSelection.missing,
                            "error": "No requested PhotoKit assets were found."
                        ],
                        endpoint: endpoint,
                        mode: control
                    )
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCollectionChangeRequest(for: album)
                    if adding {
                        request?.addAssets(assetSelection.assets as NSArray)
                    } else {
                        request?.removeAssets(assetSelection.assets as NSArray)
                    }
                } completionHandler: { success, error in
                    self.uploadControlStatus(
                        [
                            "control": control,
                            "authorization": self.photoAuthorizationStatusName(status),
                            "success": success,
                            "album_id": albumID,
                            "requested_asset_ids": assetIDs,
                            "requested_asset_count": assetIDs.count,
                            "matched_asset_count": assetSelection.assets.count,
                            "missing_asset_ids": assetSelection.missing,
                            "error": error?.localizedDescription ?? ""
                        ],
                        endpoint: endpoint,
                        mode: control
                    )
                }
            }
        }

        private func writeAndUploadPhotoAssetExport(
            assets: [PHAsset],
            requestedAssetIDs: [String],
            limit: Int,
            mode: String,
            authorizationStatus: PHAuthorizationStatus,
            endpoint: String
        ) {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-photo-export-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            } catch {
                finishUpload(["error": error.localizedDescription])
                return
            }

            let group = DispatchGroup()
            let lock = NSLock()
            var exportedURLs: [URL] = []
            var exportedResources: [[String: Any]] = []
            var warnings: [[String: Any]] = []

            for (assetIndex, asset) in assets.enumerated() {
                let resources = PHAssetResource.assetResources(for: asset)
                if resources.isEmpty {
                    warnings.append(
                        [
                            "asset": asset.localIdentifier,
                            "reason": "PhotoKit returned no asset resources."
                        ]
                    )
                    continue
                }
                for (resourceIndex, resource) in resources.enumerated() {
                    group.enter()
                    let filename = photoExportFilename(asset: asset, resource: resource, assetIndex: assetIndex, resourceIndex: resourceIndex)
                    let destination = uniqueDestination(in: root, filename: filename)
                    let options = PHAssetResourceRequestOptions()
                    options.isNetworkAccessAllowed = true
                    PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: options) { error in
                        lock.lock()
                        defer {
                            lock.unlock()
                            group.leave()
                        }
                        if let error {
                            warnings.append(
                                [
                                    "asset": asset.localIdentifier,
                                    "resource": resource.originalFilename,
                                    "reason": error.localizedDescription
                                ]
                            )
                            return
                        }
                        exportedURLs.append(destination)
                        exportedResources.append(
                            [
                                "asset": asset.localIdentifier,
                                "resource_type": self.photoAssetResourceTypeName(resource.type),
                                "original_filename": resource.originalFilename,
                                "uniform_type_identifier": resource.uniformTypeIdentifier,
                                "filename": destination.lastPathComponent,
                                "bytes": (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.intValue ?? 0
                            ]
                        )
                    }
                }
            }

            group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
                guard let self else {
                    return
                }
                do {
                    let manifestURL = root.appendingPathComponent("photo-export-manifest.json")
                    let manifest: [String: Any] = [
                        "control": "photos-export",
                        "captured_at": ISO8601DateFormatter().string(from: Date()),
                        "authorization": self.photoAuthorizationStatusName(authorizationStatus),
                        "mode": mode,
                        "limit": limit,
                        "requested_asset_ids": requestedAssetIDs,
                        "requested_asset_count": requestedAssetIDs.count,
                        "matched_asset_count": assets.count,
                        "exported_resource_count": exportedResources.count,
                        "assets": assets.map { self.photoAssetPayload($0) },
                        "exported_resources": exportedResources,
                        "warnings": warnings
                    ]
                    let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
                    try manifestData.write(to: manifestURL, options: .atomic)
                    let selectedURLs = [manifestURL] + exportedURLs
                    self.upload(
                        selectedURLs: selectedURLs,
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "photos-export",
                        cleanupURLs: selectedURLs + [root]
                    )
                } catch {
                    try? FileManager.default.removeItem(at: root)
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func photoExportFilename(asset: PHAsset, resource: PHAssetResource, assetIndex: Int, resourceIndex: Int) -> String {
            let original = resource.originalFilename.isEmpty
                ? "resource-\(resourceIndex + 1)"
                : resource.originalFilename
            let safeOriginal = safeCacheName(original)
            let assetToken = safeCacheName(asset.localIdentifier.replacingOccurrences(of: "/", with: "-"))
            let extensionText = URL(fileURLWithPath: safeOriginal).pathExtension.isEmpty
                ? (UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "dat")
                : ""
            let base = "\(assetIndex + 1)-\(resourceIndex + 1)-\(String(assetToken.prefix(80)))-\(safeOriginal)"
            if extensionText.isEmpty || base.lowercased().hasSuffix(".\(extensionText.lowercased())") {
                return base
            }
            return "\(base).\(extensionText)"
        }

        private func uploadClipboard(endpoint: String) {
            let pasteboard = UIPasteboard.general
            do {
                var selectedURLs: [URL] = []
                var manifestItems: [[String: Any]] = []
                for (itemIndex, item) in pasteboard.items.enumerated() {
                    for (representationIndex, entry) in item.enumerated() {
                        if let captured = try clipboardRepresentationFile(
                            value: entry.value,
                            typeIdentifier: entry.key,
                            itemIndex: itemIndex,
                            representationIndex: representationIndex
                        ) {
                            selectedURLs.append(captured.fileURL)
                            manifestItems.append(captured.metadata)
                        }
                    }
                }
                if selectedURLs.isEmpty, let image = pasteboard.image {
                    let fileURL = try writeTemporaryImage(image, prefix: "clipboard-image")
                    selectedURLs.append(fileURL)
                    manifestItems.append(clipboardMetadata(fileURL: fileURL, typeIdentifier: "public.jpeg", itemIndex: 0, representationIndex: 0, kind: "image", valueClass: "UIImage"))
                }
                if selectedURLs.isEmpty, let url = pasteboard.url {
                    let fileURL = try writeTemporaryText(url.absoluteString + "\n", prefix: "clipboard-url", fileExtension: "txt")
                    selectedURLs.append(fileURL)
                    manifestItems.append(clipboardMetadata(fileURL: fileURL, typeIdentifier: "public.url", itemIndex: 0, representationIndex: 0, kind: "url", valueClass: "URL"))
                }
                if selectedURLs.isEmpty,
                   let text = pasteboard.string,
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let fileURL = try writeTemporaryText(text, prefix: "clipboard-text", fileExtension: "txt")
                    selectedURLs.append(fileURL)
                    manifestItems.append(clipboardMetadata(fileURL: fileURL, typeIdentifier: "public.utf8-plain-text", itemIndex: 0, representationIndex: 0, kind: "text", valueClass: "String"))
                }
                guard !selectedURLs.isEmpty else {
                    finishUpload(["error": "Clipboard does not contain readable text, URL, image, or data representations."])
                    return
                }
                let manifestURL = try writeTemporaryJSON(
                    [
                        "control": "clipboard-import",
                        "item_count": pasteboard.items.count,
                        "representation_count": manifestItems.count,
                        "representations": manifestItems
                    ],
                    prefix: "clipboard-manifest"
                )
                selectedURLs.insert(manifestURL, at: 0)
                upload(
                    selectedURLs: selectedURLs,
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "clipboard-import",
                    cleanupURLs: selectedURLs
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func clipboardRepresentationFile(
            value: Any,
            typeIdentifier: String,
            itemIndex: Int,
            representationIndex: Int
        ) throws -> (fileURL: URL, metadata: [String: Any])? {
            let prefix = "clipboard-item-\(itemIndex + 1)-\(representationIndex + 1)"
            let valueClass = String(describing: type(of: value))
            if let image = value as? UIImage {
                let fileURL = try writeTemporaryImage(image, prefix: prefix)
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "image",
                        valueClass: valueClass
                    )
                )
            }
            if let url = value as? URL {
                let fileURL = try writeTemporaryText(url.absoluteString + "\n", prefix: prefix, fileExtension: "txt")
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "url",
                        valueClass: valueClass
                    )
                )
            }
            if let url = value as? NSURL {
                let fileURL = try writeTemporaryText(url.absoluteString ?? "", prefix: prefix, fileExtension: "txt")
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "url",
                        valueClass: valueClass
                    )
                )
            }
            if let string = value as? String,
               !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fileURL = try writeTemporaryText(string, prefix: prefix, fileExtension: "txt")
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "text",
                        valueClass: valueClass
                    )
                )
            }
            if let string = value as? NSString,
               !String(string).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let fileURL = try writeTemporaryText(String(string), prefix: prefix, fileExtension: "txt")
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "text",
                        valueClass: valueClass
                    )
                )
            }
            if let data = value as? Data {
                let fileURL = try writeTemporaryData(data, prefix: prefix, fileExtension: clipboardFileExtension(for: typeIdentifier))
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "data",
                        valueClass: valueClass
                    )
                )
            }
            if let data = value as? NSData {
                let fileURL = try writeTemporaryData(Data(referencing: data), prefix: prefix, fileExtension: clipboardFileExtension(for: typeIdentifier))
                return (
                    fileURL,
                    clipboardMetadata(
                        fileURL: fileURL,
                        typeIdentifier: typeIdentifier,
                        itemIndex: itemIndex,
                        representationIndex: representationIndex,
                        kind: "data",
                        valueClass: valueClass
                    )
                )
            }
            return nil
        }

        private func clipboardMetadata(
            fileURL: URL,
            typeIdentifier: String,
            itemIndex: Int,
            representationIndex: Int,
            kind: String,
            valueClass: String
        ) -> [String: Any] {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return [
                "item_index": itemIndex,
                "representation_index": representationIndex,
                "kind": kind,
                "value_class": valueClass,
                "type_identifier": typeIdentifier,
                "preferred_mime_type": UTType(typeIdentifier)?.preferredMIMEType ?? "",
                "filename": fileURL.lastPathComponent,
                "bytes": size
            ]
        }

        private func clipboardFileExtension(for typeIdentifier: String) -> String {
            if let type = UTType(typeIdentifier),
               let preferred = type.preferredFilenameExtension,
               !preferred.isEmpty {
                return preferred
            }
            return "dat"
        }

        private func setClipboardFromHost(endpoint: String, payload: [String: Any]) {
            let text = String(describing: payload["text"] ?? "")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                finishUpload(["error": "Clipboard text was empty."])
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                UIPasteboard.general.string = text
                self.uploadControlStatus(
                    [
                        "control": "set-clipboard",
                        "characters": text.count,
                        "bytes": text.data(using: .utf8)?.count ?? 0
                    ],
                    endpoint: endpoint,
                    mode: "set-clipboard"
                )
            }
        }

        private func setClipboardURLFromHost(endpoint: String, payload: [String: Any]) {
            let text = stringValue(payload["url"]) ?? stringValue(payload["text"]) ?? ""
            guard !text.isEmpty else {
                finishUpload(["error": "Clipboard URL was empty."])
                return
            }
            let normalized = text.contains(":") ? text : "https://\(text)"
            guard let url = URL(string: normalized), url.scheme?.isEmpty == false else {
                finishUpload(["error": "Clipboard URL was invalid."])
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                UIPasteboard.general.url = url
                self.uploadControlStatus(
                    [
                        "control": "set-clipboard-url",
                        "url": url.absoluteString,
                        "copied": true
                    ],
                    endpoint: endpoint,
                    mode: "set-clipboard-url"
                )
            }
        }

        private func setClipboardFileFromHost(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            pickerActive = true
            downloadHostExport(payload: payload) { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case let .failure(error):
                    self.pickerActive = false
                    self.finishUpload(["error": error.localizedDescription])
                case let .success(download):
                    do {
                        let clipboardRoot = try self.hostClipboardRoot()
                        let destination = self.uniqueDestination(in: clipboardRoot, filename: download.filename)
                        try FileManager.default.copyItem(at: download.fileURL, to: destination)
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        let typeIdentifier = UTType(filenameExtension: destination.pathExtension)?.identifier ?? UTType.data.identifier
                        DispatchQueue.main.async { [weak self] in
                            guard let self else {
                                return
                            }
                            var representation = "data"
                            if let provider = NSItemProvider(contentsOf: destination) {
                                UIPasteboard.general.itemProviders = [provider]
                                representation = "file-provider"
                            } else if let data = try? Data(contentsOf: destination) {
                                UIPasteboard.general.setData(data, forPasteboardType: typeIdentifier)
                            } else {
                                self.pickerActive = false
                                self.finishUpload(["error": "Copied host file could not be read for the pasteboard."])
                                return
                            }
                            self.pickerActive = false
                            self.uploadControlStatus(
                                [
                                    "control": "set-clipboard-file",
                                    "filename": destination.lastPathComponent,
                                    "stored_path": destination.path,
                                    "source_path": download.sourcePath,
                                    "bytes": download.byteCount,
                                    "type_identifier": typeIdentifier,
                                    "representation": representation,
                                    "archived": download.archived,
                                    "copied": true
                                ],
                                endpoint: endpoint,
                                mode: "set-clipboard-file"
                            )
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func presentHostExport(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker or share sheet is already open."])
                return
            }
            let export = payload["export"] as? [String: Any] ?? [:]
            let downloadText = stringValue(payload["download_url"]) ?? stringValue(export["download_url"]) ?? stringValue(payload["download_path"]) ?? stringValue(export["download_path"]) ?? ""
            guard let downloadURL = uploadURL(for: downloadText) else {
                finishUpload(["error": "Host export download URL is invalid."])
                return
            }
            let fallbackName = downloadURL.lastPathComponent.isEmpty ? "codex-host-export" : downloadURL.lastPathComponent
            let filename = safeCacheName(stringValue(payload["name"]) ?? stringValue(export["name"]) ?? fallbackName)
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the export share sheet."])
                return
            }

            pickerActive = true
            var request = URLRequest(url: downloadURL, timeoutInterval: 60)
            let token = storedUploadToken()
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            URLSession.shared.downloadTask(with: request) { [weak self] temporaryURL, response, error in
                guard let self else {
                    return
                }
                if let error {
                    DispatchQueue.main.async {
                        self.pickerActive = false
                        self.finishUpload(["error": error.localizedDescription])
                    }
                    return
                }
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(statusCode), let temporaryURL else {
                    DispatchQueue.main.async {
                        self.pickerActive = false
                        self.finishUpload(["error": "Host export download failed.", "status": statusCode])
                    }
                    return
                }
                do {
                    let folderURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("CodexHostExport-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                    let fileURL = folderURL.appendingPathComponent(filename)
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        try FileManager.default.removeItem(at: fileURL)
                    }
                    try FileManager.default.moveItem(at: temporaryURL, to: fileURL)
                    DispatchQueue.main.async {
                        let activity = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
                        activity.popoverPresentationController?.sourceView = webView
                        activity.completionWithItemsHandler = { activityType, completed, _items, activityError in
                            self.pickerActive = false
                            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                            let sourcePath = self.stringValue(payload["source_path"]) ?? self.stringValue(export["source_path"]) ?? ""
                            try? FileManager.default.removeItem(at: folderURL)
                            if let activityError {
                                self.finishUpload(["error": activityError.localizedDescription])
                                return
                            }
                            self.uploadControlStatus(
                                [
                                    "control": "host-file-export",
                                    "completed": completed,
                                    "activity_type": activityType?.rawValue ?? "",
                                    "filename": filename,
                                    "source_path": sourcePath,
                                    "bytes": size,
                                    "archived": (payload["archived"] as? Bool) ?? (export["archived"] as? Bool) ?? false
                                ],
                                endpoint: endpoint,
                                mode: "host-file-export"
                            )
                        }
                        presenter.present(activity, animated: true)
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.pickerActive = false
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }.resume()
        }

        private func saveHostFileToDocuments(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            pickerActive = true
            downloadHostExport(payload: payload) { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case let .failure(error):
                    self.pickerActive = false
                    self.finishUpload(["error": error.localizedDescription])
                case let .success(download):
                    do {
                        let saveRoot = try self.hostDocumentsRoot()
                        let destination = self.uniqueDestination(in: saveRoot, filename: download.filename)
                        try FileManager.default.copyItem(at: download.fileURL, to: destination)
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.uploadControlStatus(
                            [
                                "control": "save-file",
                                "filename": destination.lastPathComponent,
                                "saved_path": destination.path,
                                "source_path": download.sourcePath,
                                "bytes": download.byteCount,
                                "archived": download.archived
                            ],
                            endpoint: endpoint,
                            mode: "save-file"
                        )
                    } catch {
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func uploadAppDocumentsList(endpoint: String) {
            do {
                let root = try hostDocumentsRoot()
                let records = try appDocumentRecords(in: root, limit: 2_000)
                let totalBytes = records.reduce(0) { partial, record in
                    partial + ((record["bytes"] as? Int) ?? 0)
                }
                uploadControlStatus(
                    [
                        "control": "app-documents-list",
                        "root": root.path,
                        "record_count": records.count,
                        "total_bytes": totalBytes,
                        "truncated": records.count >= 2_000,
                        "records": records
                    ],
                    endpoint: endpoint,
                    mode: "app-documents-list"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func exportAppDocuments(endpoint: String, payload: [String: Any]) {
            do {
                let paths = try appDocumentPathStrings(from: payload, allowRoot: true)
                let urls = try paths.map { path in
                    try resolveAppDocumentURL(path, allowRoot: true)
                }
                upload(
                    selectedURLs: urls,
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "app-documents-export"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func deleteAppDocuments(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            do {
                let root = try hostDocumentsRoot()
                let paths = try appDocumentPathStrings(from: payload, allowRoot: false)
                let urls = try paths.map { path in
                    try resolveAppDocumentURL(path, allowRoot: false)
                }
                let deleted = urls.map { appDocumentRecord(for: $0, root: root) }
                for url in urls {
                    try FileManager.default.removeItem(at: url)
                }
                uploadControlStatus(
                    [
                        "control": "app-documents-delete",
                        "deleted_count": deleted.count,
                        "deleted": deleted
                    ],
                    endpoint: endpoint,
                    mode: "app-documents-delete"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func saveHostMediaToPhotos(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            pickerActive = true
            downloadHostExport(payload: payload) { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case let .failure(error):
                    self.pickerActive = false
                    self.finishUpload(["error": error.localizedDescription])
                case let .success(download):
                    guard let mediaKind = self.photosMediaKind(for: download.fileURL) else {
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.finishUpload(["error": "Save media requires an image or video file."])
                        return
                    }
                    PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
                        guard let self else {
                            return
                        }
                        guard status == .authorized || status == .limited else {
                            try? FileManager.default.removeItem(at: download.cleanupURL)
                            self.pickerActive = false
                            self.finishUpload(["error": "Photos add permission was denied."])
                            return
                        }
                        PHPhotoLibrary.shared().performChanges {
                            if mediaKind == "image" {
                                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: download.fileURL)
                            } else {
                                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: download.fileURL)
                            }
                        } completionHandler: { [weak self] success, error in
                            guard let self else {
                                return
                            }
                            try? FileManager.default.removeItem(at: download.cleanupURL)
                            self.pickerActive = false
                            if let error {
                                self.finishUpload(["error": error.localizedDescription])
                                return
                            }
                            self.uploadControlStatus(
                                [
                                    "control": "save-media",
                                    "filename": download.filename,
                                    "source_path": download.sourcePath,
                                    "bytes": download.byteCount,
                                    "media_kind": mediaKind,
                                    "saved_to_photos": success
                                ],
                                endpoint: endpoint,
                                mode: "save-media"
                            )
                        }
                    }
                }
            }
        }

        private func downloadHostExport(payload: [String: Any], completion: @escaping (Result<HostDownloadedFile, Error>) -> Void) {
            let export = payload["export"] as? [String: Any] ?? [:]
            let downloadText = stringValue(payload["download_url"]) ?? stringValue(export["download_url"]) ?? stringValue(payload["download_path"]) ?? stringValue(export["download_path"]) ?? ""
            guard let downloadURL = uploadURL(for: downloadText) else {
                completion(.failure(codexError("Host download URL is invalid.")))
                return
            }
            let fallbackName = downloadURL.lastPathComponent.isEmpty ? "codex-host-file" : downloadURL.lastPathComponent
            let filename = safeCacheName(stringValue(payload["name"]) ?? stringValue(export["name"]) ?? fallbackName)
            var request = URLRequest(url: downloadURL, timeoutInterval: 60)
            let token = storedUploadToken()
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            URLSession.shared.downloadTask(with: request) { [weak self] temporaryURL, response, error in
                guard let self else {
                    return
                }
                if let error {
                    completion(.failure(error))
                    return
                }
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(statusCode), let temporaryURL else {
                    completion(.failure(self.codexError("Host file download failed.")))
                    return
                }
                do {
                    let folderURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("CodexHostDownload-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                    let fileURL = folderURL.appendingPathComponent(filename)
                    try FileManager.default.moveItem(at: temporaryURL, to: fileURL)
                    let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    let sourcePath = self.stringValue(payload["source_path"]) ?? self.stringValue(export["source_path"]) ?? ""
                    let archived = (payload["archived"] as? Bool) ?? (export["archived"] as? Bool) ?? false
                    completion(
                        .success(
                            HostDownloadedFile(
                                fileURL: fileURL,
                                cleanupURL: folderURL,
                                filename: filename,
                                sourcePath: sourcePath,
                                archived: archived,
                                byteCount: size
                            )
                        )
                    )
                } catch {
                    completion(.failure(error))
                }
            }.resume()
        }

        private func openHostURL(endpoint: String, payload: [String: Any]) {
            let text = stringValue(payload["url"]) ?? stringValue(payload["text"]) ?? ""
            guard !text.isEmpty else {
                finishUpload(["error": "URL was empty."])
                return
            }
            let normalized = text.contains(":") ? text : "https://\(text)"
            guard let url = URL(string: normalized), url.scheme?.isEmpty == false else {
                finishUpload(["error": "URL was invalid."])
                return
            }
            DispatchQueue.main.async { [weak self] in
                UIApplication.shared.open(url, options: [:]) { success in
                    self?.uploadControlStatus(
                        [
                            "control": "open-url",
                            "url": url.absoluteString,
                            "opened": success
                        ],
                        endpoint: endpoint,
                        mode: "open-url"
                    )
                }
            }
        }

        private func reloadWebView(endpoint: String, payload: [String: Any]) {
            let ignoreCache = boolValue(payload["ignore_cache"]) ?? true
            DispatchQueue.main.async { [weak self] in
                guard let self, let webView = self.webView else {
                    self?.finishUpload(["error": "Web view is not available."])
                    return
                }
                let currentURL = webView.url?.absoluteString ?? ""
                self.finishUpload([
                    "control": "webview-reload",
                    "url": currentURL,
                    "ignore_cache": ignoreCache
                ])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if ignoreCache, let url = webView.url {
                        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
                    } else {
                        webView.reload()
                    }
                }
            }
        }

        private func navigateWebView(endpoint: String, payload: [String: Any]) {
            let text = stringValue(payload["url"]) ?? stringValue(payload["text"]) ?? ""
            guard !text.isEmpty else {
                finishUpload(["error": "Web view navigation URL was empty."])
                return
            }
            let normalized = text.contains(":") ? text : "https://\(text)"
            guard let url = URL(string: normalized), url.scheme?.isEmpty == false else {
                finishUpload(["error": "Web view navigation URL was invalid."])
                return
            }
            let reloadIgnoringCache = boolValue(payload["reload_ignoring_cache"]) ?? true
            let allowExternal = boolValue(payload["allow_external"]) ?? false
            DispatchQueue.main.async { [weak self] in
                guard let self, let webView = self.webView else {
                    self?.finishUpload(["error": "Web view is not available."])
                    return
                }
                if self.canLoadInCodexWebView(url) {
                    self.finishUpload([
                        "control": "webview-navigate",
                        "url": url.absoluteString,
                        "loaded_in_webview": true,
                        "reload_ignoring_cache": reloadIgnoringCache
                    ])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        let cachePolicy: NSURLRequest.CachePolicy = reloadIgnoringCache ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
                        webView.load(URLRequest(url: url, cachePolicy: cachePolicy, timeoutInterval: 15))
                    }
                    return
                }
                guard allowExternal else {
                    self.finishUpload(["error": "URL is outside the managed WKWebView host allowlist.", "url": url.absoluteString])
                    return
                }
                self.finishUpload([
                    "control": "webview-navigate",
                    "url": url.absoluteString,
                    "loaded_in_webview": false,
                    "opened_external": true
                ])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.openExternally(url)
                }
            }
        }

        private func evaluateWebViewJavaScript(endpoint: String, payload: [String: Any]) {
            let script = rawStringValue(payload["script"])
                ?? rawStringValue(payload["code"])
                ?? rawStringValue(payload["javascript"])
                ?? rawStringValue(payload["js"])
                ?? rawStringValue(payload["text"])
                ?? ""
            guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                finishUpload(["error": "Web view JavaScript source was empty."])
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let webView = self.webView else {
                    self?.finishUpload(["error": "Web view is not available."])
                    return
                }
                webView.evaluateJavaScript(script) { [weak self] result, error in
                    guard let self else {
                        return
                    }
                    if let error {
                        self.finishUpload(["error": error.localizedDescription])
                        return
                    }
                    self.uploadControlStatus(
                        [
                            "control": "webview-evaluate",
                            "url": webView.url?.absoluteString ?? "",
                            "title": webView.title ?? "",
                            "script_bytes": script.utf8.count,
                            "result_type": result.map { String(describing: type(of: $0)) } ?? "nil",
                            "result": self.webViewJavaScriptJSONValue(result)
                        ],
                        endpoint: endpoint,
                        mode: "webview-evaluate"
                    )
                }
            }
        }

        private func runShortcut(endpoint: String, payload: [String: Any]) {
            let name = stringValue(payload["name"]) ?? stringValue(payload["shortcut"]) ?? stringValue(payload["text"]) ?? ""
            guard !name.isEmpty else {
                finishUpload(["error": "Shortcut name was empty."])
                return
            }
            var components = URLComponents()
            components.scheme = "shortcuts"
            components.host = "run-shortcut"
            var queryItems = [URLQueryItem(name: "name", value: name)]
            let input = (stringValue(payload["input"]) ?? "").lowercased()
            let inputText = stringValue(payload["text"]) ?? stringValue(payload["body"]) ?? ""
            if input == "clipboard" {
                queryItems.append(URLQueryItem(name: "input", value: "clipboard"))
            } else if input == "text" || !inputText.isEmpty {
                queryItems.append(URLQueryItem(name: "input", value: "text"))
                queryItems.append(URLQueryItem(name: "text", value: inputText))
            }
            components.queryItems = queryItems
            guard let url = components.url else {
                finishUpload(["error": "Shortcut URL could not be built."])
                return
            }
            openSystemURL(
                url,
                endpoint: endpoint,
                mode: "run-shortcut",
                control: "run-shortcut",
                extra: [
                    "shortcut": name,
                    "input": input,
                    "text_characters": inputText.count
                ]
            )
        }

        private func presentTextShare(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker or share sheet is already open."])
                return
            }
            let text = stringValue(payload["text"]) ?? stringValue(payload["body"]) ?? ""
            guard !text.isEmpty else {
                finishUpload(["error": "Share text was empty."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the text share sheet."])
                return
            }
            pickerActive = true
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = webView
                activity.completionWithItemsHandler = { activityType, completed, _items, activityError in
                    self.pickerActive = false
                    if let activityError {
                        self.finishUpload(["error": activityError.localizedDescription])
                        return
                    }
                    self.uploadControlStatus(
                        [
                            "control": "native-share-text",
                            "completed": completed,
                            "activity_type": activityType?.rawValue ?? "",
                            "characters": text.count
                        ],
                        endpoint: endpoint,
                        mode: "share-text"
                    )
                }
                presenter.present(activity, animated: true)
            }
        }

        private func openPhoneDialer(endpoint: String, payload: [String: Any]) {
            let phone = stringValue(payload["phone"]) ?? stringValue(payload["text"]) ?? ""
            let normalized = phone.filter { "+0123456789*#;,".contains($0) }
            guard !normalized.isEmpty, let url = URL(string: "tel:\(normalized)") else {
                finishUpload(["error": "Phone number was empty or invalid."])
                return
            }
            openSystemURL(
                url,
                endpoint: endpoint,
                mode: "dial-phone",
                control: "phone-dialer",
                extra: ["phone": phone]
            )
        }

        private func composeSMS(endpoint: String, payload: [String: Any]) {
            let recipient = stringValue(payload["recipient"]) ?? stringValue(payload["phone"]) ?? stringValue(payload["text"]) ?? ""
            let normalized = recipient.filter { "+0123456789*#;,".contains($0) }
            let body = stringValue(payload["body"]) ?? stringValue(payload["message"]) ?? ""
            guard !normalized.isEmpty || !body.isEmpty else {
                finishUpload(["error": "SMS recipient and body were empty."])
                return
            }
            var components = URLComponents()
            components.scheme = "sms"
            components.path = normalized
            if !body.isEmpty {
                components.queryItems = [URLQueryItem(name: "body", value: body)]
            }
            guard let url = components.url else {
                finishUpload(["error": "SMS URL could not be built."])
                return
            }
            openSystemURL(
                url,
                endpoint: endpoint,
                mode: "compose-sms",
                control: "compose-sms",
                extra: [
                    "recipient": recipient,
                    "body_characters": body.count
                ]
            )
        }

        private func composeEmail(endpoint: String, payload: [String: Any]) {
            let recipient = stringValue(payload["recipient"]) ?? stringValue(payload["email"]) ?? stringValue(payload["text"]) ?? ""
            let subject = stringValue(payload["subject"]) ?? ""
            let body = stringValue(payload["body"]) ?? stringValue(payload["message"]) ?? ""
            guard !recipient.isEmpty || !subject.isEmpty || !body.isEmpty else {
                finishUpload(["error": "Email recipient, subject, and body were empty."])
                return
            }
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = recipient
            var queryItems: [URLQueryItem] = []
            if !subject.isEmpty {
                queryItems.append(URLQueryItem(name: "subject", value: subject))
            }
            if !body.isEmpty {
                queryItems.append(URLQueryItem(name: "body", value: body))
            }
            components.queryItems = queryItems.isEmpty ? nil : queryItems
            guard let url = components.url else {
                finishUpload(["error": "Email URL could not be built."])
                return
            }
            openSystemURL(
                url,
                endpoint: endpoint,
                mode: "compose-email",
                control: "compose-email",
                extra: [
                    "recipient": recipient,
                    "subject": subject,
                    "body_characters": body.count
                ]
            )
        }

        private func authenticateDeviceOwner(endpoint: String, payload: [String: Any]) {
            let reason = stringValue(payload["reason"]) ?? stringValue(payload["text"]) ?? "Authenticate Codex iPhone control."
            let policyName = (stringValue(payload["policy"]) ?? "owner").lowercased()
            let policy: LAPolicy = policyName == "biometrics" ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
            let context = LAContext()
            context.localizedCancelTitle = "Cancel"
            var evaluationError: NSError?
            guard context.canEvaluatePolicy(policy, error: &evaluationError) else {
                uploadControlStatus(
                    [
                        "control": "authenticate-owner",
                        "authenticated": false,
                        "available": false,
                        "policy": policyName,
                        "biometry_type": biometryTypeName(context.biometryType),
                        "error": evaluationError?.localizedDescription ?? "Authentication policy is not available."
                    ],
                    endpoint: endpoint,
                    mode: "authenticate-owner"
                )
                return
            }
            context.evaluatePolicy(policy, localizedReason: reason) { [weak self] success, error in
                guard let self else {
                    return
                }
                self.uploadControlStatus(
                    [
                        "control": "authenticate-owner",
                        "authenticated": success,
                        "available": true,
                        "policy": policyName,
                        "biometry_type": self.biometryTypeName(context.biometryType),
                        "reason": reason,
                        "error": error?.localizedDescription ?? ""
                    ],
                    endpoint: endpoint,
                    mode: "authenticate-owner"
                )
            }
        }

        private func biometryTypeName(_ type: LABiometryType) -> String {
            switch type {
            case .faceID:
                return "face_id"
            case .touchID:
                return "touch_id"
            case .opticID:
                return "optic_id"
            case .none:
                return "none"
            @unknown default:
                return "unknown"
            }
        }

        private func openAppSettings(endpoint: String, payload: [String: Any]) {
            guard let url = URL(string: UIApplication.openSettingsURLString) else {
                finishUpload(["error": "Settings URL could not be built."])
                return
            }
            openSystemURL(
                url,
                endpoint: endpoint,
                mode: "open-settings",
                control: "open-settings",
                extra: ["target": stringValue(payload["target"]) ?? "app-settings"]
            )
        }

        private func openSystemURL(_ url: URL, endpoint: String, mode: String, control: String, extra: [String: Any] = [:]) {
            DispatchQueue.main.async { [weak self] in
                UIApplication.shared.open(url, options: [:]) { success in
                    guard let self else {
                        return
                    }
                    var payload = extra
                    payload["control"] = control
                    payload["url"] = url.absoluteString
                    payload["opened"] = success
                    self.uploadControlStatus(payload, endpoint: endpoint, mode: mode)
                }
            }
        }

        private func postLocalNotification(endpoint: String, payload: [String: Any]) {
            let title = stringValue(payload["title"]) ?? "Codex"
            let body = stringValue(payload["body"]) ?? stringValue(payload["text"]) ?? ""
            guard !body.isEmpty else {
                finishUpload(["error": "Notification body was empty."])
                return
            }
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Notification permission was denied."])
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let identifier = "CodexHostNotification-\(UUID().uuidString)"
                let request = UNNotificationRequest(
                    identifier: identifier,
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
                )
                center.add(request) { [weak self] addError in
                    guard let self else {
                        return
                    }
                    if let addError {
                        self.finishUpload(["error": addError.localizedDescription])
                        return
                    }
                    self.uploadControlStatus(
                        [
                            "control": "local-notification",
                            "identifier": identifier,
                            "title": title,
                            "body": body,
                            "scheduled": true
                        ],
                        endpoint: endpoint,
                        mode: "local-notification"
                    )
                }
            }
        }

        private func runHapticCommand(endpoint: String, payload: [String: Any]) {
            let rawCount = payload["count"] as? Int ?? Int(stringValue(payload["count"]) ?? "") ?? 1
            let count = max(1, min(5, rawCount))
            let pattern = (stringValue(payload["pattern"]) ?? "impact").lowercased()
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                var fired = 0
                func fire() {
                    fired += 1
                    switch pattern {
                    case "success":
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case "warning":
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    case "error":
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    case "vibrate":
                        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                    default:
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    }
                    if fired < count {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            fire()
                        }
                    } else {
                        self.uploadControlStatus(
                            [
                                "control": "haptics",
                                "pattern": pattern,
                                "count": count
                            ],
                            endpoint: endpoint,
                            mode: "haptics"
                        )
                    }
                }
                fire()
            }
        }

        private func speakHostText(endpoint: String, payload: [String: Any]) {
            let text = stringValue(payload["text"]) ?? stringValue(payload["body"]) ?? ""
            guard !text.isEmpty else {
                finishUpload(["error": "Speech text was empty."])
                return
            }
            let rawRate: Float
            if let number = payload["rate"] as? NSNumber {
                rawRate = number.floatValue
            } else {
                rawRate = Float(stringValue(payload["rate"]) ?? "") ?? AVSpeechUtteranceDefaultSpeechRate
            }
            let rate = max(0.1, min(0.7, rawRate))
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                if self.speechSynthesizer.isSpeaking {
                    self.speechSynthesizer.stopSpeaking(at: .immediate)
                }
                let utterance = AVSpeechUtterance(string: text)
                utterance.rate = rate
                self.speechEndpoint = endpoint
                self.speechPayload = [
                    "control": "speak-text",
                    "characters": text.count,
                    "rate": rate
                ]
                self.speechSynthesizer.speak(utterance)
            }
        }

        private func playHostAudio(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            pickerActive = true
            downloadHostExport(payload: payload) { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case let .failure(error):
                    self.pickerActive = false
                    self.finishUpload(["error": error.localizedDescription])
                case let .success(download):
                    DispatchQueue.main.async {
                        do {
                            let session = AVAudioSession.sharedInstance()
                            try session.setCategory(.playback, mode: .default)
                            try session.setActive(true)
                            let player = try AVAudioPlayer(contentsOf: download.fileURL)
                            player.delegate = self
                            self.audioPlayer?.stop()
                            if let cleanup = self.audioPlaybackCleanupURL {
                                try? FileManager.default.removeItem(at: cleanup)
                            }
                            self.audioPlaybackCleanupURL = download.cleanupURL
                            self.audioPlayer = player
                            guard player.play() else {
                                self.pickerActive = false
                                self.finishUpload(["error": "Audio playback did not start."])
                                try? FileManager.default.removeItem(at: download.cleanupURL)
                                return
                            }
                            self.pickerActive = false
                            self.uploadControlStatus(
                                [
                                    "control": "play-audio",
                                    "filename": download.filename,
                                    "source_path": download.sourcePath,
                                    "bytes": download.byteCount,
                                    "duration": player.duration,
                                    "started": true
                                ],
                                endpoint: endpoint,
                                mode: "play-audio"
                            )
                        } catch {
                            self.pickerActive = false
                            try? FileManager.default.removeItem(at: download.cleanupURL)
                            self.finishUpload(["error": error.localizedDescription])
                        }
                    }
                }
            }
        }

        private func uploadMediaLibraryCatalog(endpoint: String) {
            requestMediaLibraryAccess { [weak self] granted, status in
                guard let self else {
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Media library access was denied.", "authorization": status])
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let songs = MPMediaQuery.songs().items ?? []
                        let albumCollections = MPMediaQuery.albums().collections ?? []
                        let playlistCollections = MPMediaQuery.playlists().collections ?? []
                        let payload: [String: Any] = [
                            "control": "media-library",
                            "captured_at": ISO8601DateFormatter().string(from: Date()),
                            "authorization": status,
                            "song_count": songs.count,
                            "album_count": albumCollections.count,
                            "playlist_count": playlistCollections.count,
                            "songs": songs.map { self.mediaItemPayload($0) },
                            "albums": albumCollections.map { self.mediaCollectionPayload($0, kind: "album") },
                            "playlists": playlistCollections.map { self.mediaCollectionPayload($0, kind: "playlist") }
                        ]
                        let fileURL = try self.writeTemporaryJSON(payload, prefix: "media-library")
                        self.upload(
                            selectedURLs: [fileURL],
                            token: self.storedUploadToken(),
                            endpoint: endpoint,
                            mode: "media-library",
                            cleanupURLs: [fileURL]
                        )
                    } catch {
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func playMediaItem(endpoint: String, payload: [String: Any]) {
            guard let persistentID = uint64Value(payload["persistent_id"] ?? payload["media_id"] ?? payload["id"] ?? payload["text"]) else {
                finishUpload(["error": "Media persistent ID is required."])
                return
            }
            requestMediaLibraryAccess { [weak self] granted, status in
                guard let self else {
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Media library access was denied.", "authorization": status])
                    return
                }
                let predicate = MPMediaPropertyPredicate(
                    value: NSNumber(value: persistentID),
                    forProperty: MPMediaItemPropertyPersistentID
                )
                let query = MPMediaQuery.songs()
                query.addFilterPredicate(predicate)
                guard let item = query.items?.first else {
                    self.finishUpload(["error": "Media item was not found.", "persistent_id": String(persistentID)])
                    return
                }
                DispatchQueue.main.async {
                    let player = MPMusicPlayerController.applicationMusicPlayer
                    player.setQueue(with: query)
                    player.play()
                    self.uploadControlStatus(
                        [
                            "control": "play-media-item",
                            "persistent_id": String(persistentID),
                            "item": self.mediaItemPayload(item),
                            "playback_state": self.mediaPlaybackStateName(player.playbackState)
                        ],
                        endpoint: endpoint,
                        mode: "play-media-item"
                    )
                }
            }
        }

        private func runMediaControl(endpoint: String, payload: [String: Any]) {
            let action = (stringValue(payload["action"]) ?? stringValue(payload["text"]) ?? "play").lowercased()
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                let player = MPMusicPlayerController.applicationMusicPlayer
                switch action {
                case "play", "resume":
                    player.play()
                case "pause":
                    player.pause()
                case "stop":
                    player.stop()
                case "next", "skip-next":
                    player.skipToNextItem()
                case "previous", "prev", "skip-previous":
                    player.skipToPreviousItem()
                default:
                    self.finishUpload(["error": "Unsupported media-control action: \(action)"])
                    return
                }
                self.uploadControlStatus(
                    [
                        "control": "media-control",
                        "action": action,
                        "playback_state": self.mediaPlaybackStateName(player.playbackState),
                        "now_playing": player.nowPlayingItem.map { self.mediaItemPayload($0) } ?? [:]
                    ],
                    endpoint: endpoint,
                    mode: "media-control"
                )
            }
        }

        private func requestMediaLibraryAccess(_ completion: @escaping (Bool, String) -> Void) {
            let status = MPMediaLibrary.authorizationStatus()
            if status == .notDetermined {
                MPMediaLibrary.requestAuthorization { newStatus in
                    DispatchQueue.main.async {
                        completion(newStatus == .authorized, self.mediaAuthorizationStatusName(newStatus))
                    }
                }
                return
            }
            completion(status == .authorized, mediaAuthorizationStatusName(status))
        }

        private func mediaItemPayload(_ item: MPMediaItem) -> [String: Any] {
            [
                "persistent_id": String(item.persistentID),
                "title": item.title ?? "",
                "artist": item.artist ?? "",
                "album_title": item.albumTitle ?? "",
                "album_artist": item.albumArtist ?? "",
                "genre": item.genre ?? "",
                "composer": item.composer ?? "",
                "playback_duration": item.playbackDuration,
                "disc_number": item.discNumber,
                "disc_count": item.discCount,
                "track_number": item.albumTrackNumber,
                "track_count": item.albumTrackCount,
                "media_type_raw": item.mediaType.rawValue,
                "is_cloud_item": item.isCloudItem,
                "has_protected_asset": item.hasProtectedAsset,
                "asset_url": item.assetURL?.absoluteString ?? "",
                "last_played_date": isoString(item.lastPlayedDate),
                "play_count": item.playCount,
                "skip_count": item.skipCount,
                "rating": item.rating
            ]
        }

        private func mediaCollectionPayload(_ collection: MPMediaItemCollection, kind: String) -> [String: Any] {
            [
                "kind": kind,
                "persistent_id": String(collection.persistentID),
                "representative_item": collection.representativeItem.map { mediaItemPayload($0) } ?? [:],
                "item_count": collection.items.count,
                "items": collection.items.prefix(100).map { mediaItemPayload($0) },
                "title": collection.value(forProperty: MPMediaPlaylistPropertyName) as? String
                    ?? collection.representativeItem?.albumTitle
                    ?? collection.representativeItem?.title
                    ?? ""
            ]
        }

        private func mediaAuthorizationStatusName(_ status: MPMediaLibraryAuthorizationStatus) -> String {
            switch status {
            case .notDetermined:
                return "not_determined"
            case .denied:
                return "denied"
            case .restricted:
                return "restricted"
            case .authorized:
                return "authorized"
            @unknown default:
                return "unknown"
            }
        }

        private func mediaPlaybackStateName(_ state: MPMusicPlaybackState) -> String {
            switch state {
            case .stopped:
                return "stopped"
            case .playing:
                return "playing"
            case .paused:
                return "paused"
            case .interrupted:
                return "interrupted"
            case .seekingForward:
                return "seeking_forward"
            case .seekingBackward:
                return "seeking_backward"
            @unknown default:
                return "unknown"
            }
        }

        private func captureScreenSnapshot(endpoint: String, payload: [String: Any]) {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                guard let targetView = self.webView?.window ?? self.webView else {
                    self.finishUpload(["error": "No foreground view is available to capture."])
                    return
                }
                let bounds = targetView.bounds
                guard bounds.width > 0, bounds.height > 0 else {
                    self.finishUpload(["error": "Foreground view has no drawable size."])
                    return
                }
                let renderer = UIGraphicsImageRenderer(bounds: bounds)
                let image = renderer.image { _ in
                    targetView.drawHierarchy(in: bounds, afterScreenUpdates: true)
                }
                let format = (self.stringValue(payload["format"]) ?? "jpeg").lowercased()
                let imageData: Data?
                let fileExtension: String
                if format == "png" {
                    imageData = image.pngData()
                    fileExtension = "png"
                } else {
                    imageData = image.jpegData(compressionQuality: 0.9)
                    fileExtension = "jpg"
                }
                guard let data = imageData else {
                    self.finishUpload(["error": "Could not encode screen snapshot."])
                    return
                }
                do {
                    let fileURL = try self.writeTemporaryData(data, prefix: "screen-snapshot", fileExtension: fileExtension)
                    self.upload(
                        selectedURLs: [fileURL],
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "screen-snapshot",
                        cleanupURLs: [fileURL]
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func fetchURLFromPhone(endpoint: String, payload: [String: Any]) {
            let rawURL = stringValue(payload["url"]) ?? stringValue(payload["text"]) ?? ""
            guard !rawURL.isEmpty else {
                finishUpload(["error": "Fetch URL was empty."])
                return
            }
            let normalized = rawURL.contains(":") ? rawURL : "https://\(rawURL)"
            guard let url = URL(string: normalized),
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme) else {
                finishUpload(["error": "Fetch URL must be HTTP or HTTPS."])
                return
            }
            let rawMaxBytes = payload["max_bytes"] as? Int ?? Int(stringValue(payload["max_bytes"]) ?? "") ?? 1_048_576
            let maxBytes = max(1024, min(1_048_576, rawMaxBytes))
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "GET"
            request.setValue("CodexIPhone/1.0", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
                self?.uploadHTTPResponse(
                    data: data,
                    response: response,
                    error: error,
                    url: url,
                    maxBytes: maxBytes,
                    endpoint: endpoint,
                    mode: "iphone-network-fetch",
                    control: "iphone-network-fetch",
                    requestMetadata: ["method": "GET"]
                )
            }.resume()
        }

        private func performHTTPURLRequestFromPhone(endpoint: String, payload: [String: Any]) {
            let rawURL = stringValue(payload["url"]) ?? stringValue(payload["text"]) ?? ""
            guard !rawURL.isEmpty else {
                finishUpload(["error": "HTTP request URL was empty."])
                return
            }
            let normalized = rawURL.contains(":") ? rawURL : "https://\(rawURL)"
            guard let url = URL(string: normalized),
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme) else {
                finishUpload(["error": "HTTP request URL must be HTTP or HTTPS."])
                return
            }
            let method = (stringValue(payload["method"]) ?? "GET").uppercased()
            let allowedMethods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
            guard allowedMethods.contains(method) else {
                finishUpload(["error": "HTTP request method was not supported."])
                return
            }
            let rawMaxBytes = payload["max_bytes"] as? Int ?? Int(stringValue(payload["max_bytes"]) ?? "") ?? 1_048_576
            let maxBytes = max(1024, min(1_048_576, rawMaxBytes))
            let body = stringValue(payload["body"]) ?? ""
            let bodyData = body.data(using: .utf8) ?? Data()
            let rawHeaders = payload["headers"] as? [String: Any] ?? [:]
            var request = URLRequest(url: url, timeoutInterval: 45)
            request.httpMethod = method
            var requestHeaders: [String: String] = [:]
            for (key, value) in rawHeaders {
                let header = key.trimmingCharacters(in: .whitespacesAndNewlines)
                let headerValue = stringValue(value) ?? ""
                guard !header.isEmpty, !headerValue.isEmpty else {
                    continue
                }
                request.setValue(headerValue, forHTTPHeaderField: header)
                requestHeaders[header] = headerValue
            }
            if request.value(forHTTPHeaderField: "User-Agent") == nil {
                request.setValue("CodexIPhone/1.0", forHTTPHeaderField: "User-Agent")
            }
            if !bodyData.isEmpty, method != "HEAD" {
                request.httpBody = bodyData
                if request.value(forHTTPHeaderField: "Content-Type") == nil {
                    request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
                }
            }
            URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
                self?.uploadHTTPResponse(
                    data: data,
                    response: response,
                    error: error,
                    url: url,
                    maxBytes: maxBytes,
                    endpoint: endpoint,
                    mode: "iphone-http-request",
                    control: "iphone-http-request",
                    requestMetadata: [
                        "method": method,
                        "request_headers": requestHeaders,
                        "request_body_bytes": bodyData.count
                    ]
                )
            }.resume()
        }

        private func uploadHTTPResponse(
            data: Data?,
            response: URLResponse?,
            error: Error?,
            url: URL,
            maxBytes: Int,
            endpoint: String,
            mode: String,
            control: String,
            requestMetadata: [String: Any]
        ) {
            if let error {
                finishUpload(["error": error.localizedDescription])
                return
            }
            let httpResponse = response as? HTTPURLResponse
            let statusCode = httpResponse?.statusCode ?? 0
            let body = data ?? Data()
            let truncated = body.count > maxBytes
            let savedBody = Data(body.prefix(maxBytes))
            let mimeType = response?.mimeType ?? "application/octet-stream"
            let fileExtension = preferredFileExtension(mimeType: mimeType, url: url)
            do {
                let bodyURL = try writeTemporaryData(savedBody, prefix: "\(mode)-body", fileExtension: fileExtension)
                var metadata: [String: Any] = [
                    "captured_at": ISO8601DateFormatter().string(from: Date()),
                    "control": control,
                    "url": url.absoluteString,
                    "status": statusCode,
                    "mime_type": mimeType,
                    "bytes_received": body.count,
                    "bytes_saved": savedBody.count,
                    "truncated": truncated,
                    "headers": httpHeadersPayload(httpResponse)
                ]
                for (key, value) in requestMetadata {
                    metadata[key] = value
                }
                let metadataURL = try writeTemporaryJSON(metadata, prefix: "\(mode)-metadata")
                upload(
                    selectedURLs: [metadataURL, bodyURL],
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: mode,
                    cleanupURLs: [metadataURL, bodyURL]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func runNetworkProbe(endpoint: String, payload: [String: Any]) {
            let rawTargets = payload["targets"] as? [[String: Any]] ?? []
            guard !rawTargets.isEmpty else {
                finishUpload(["error": "Network probe targets were empty."])
                return
            }
            let rawTimeoutMS = payload["timeout_ms"] as? Int ?? Int(stringValue(payload["timeout_ms"]) ?? "") ?? 2500
            let timeoutMS = max(500, min(10_000, rawTimeoutMS))
            let timeoutSeconds = Double(timeoutMS) / 1000.0
            let started = Date()
            let group = DispatchGroup()
            let lock = NSLock()
            var results: [[String: Any]] = []

            for target in rawTargets.prefix(32) {
                let host = stringValue(target["host"]) ?? ""
                let rawPort = target["port"] as? Int ?? Int(stringValue(target["port"]) ?? "") ?? 0
                let label = stringValue(target["label"]) ?? "\(host):\(rawPort)"
                guard !host.isEmpty, rawPort > 0, rawPort <= 65_535 else {
                    results.append([
                        "label": label,
                        "host": host,
                        "port": rawPort,
                        "reachable": false,
                        "state": "invalid"
                    ])
                    continue
                }
                group.enter()
                let targetStarted = Date()
                let connection = NWConnection(
                    host: NWEndpoint.Host(host),
                    port: NWEndpoint.Port(rawValue: UInt16(rawPort))!,
                    using: .tcp
                )
                let queue = DispatchQueue(label: "local.codex.iphone.network-probe.\(UUID().uuidString)")
                var finished = false

                func finish(state: String, reachable: Bool, error: String = "") {
                    if finished {
                        return
                    }
                    finished = true
                    connection.cancel()
                    let elapsedMS = Int(Date().timeIntervalSince(targetStarted) * 1000)
                    lock.lock()
                    results.append([
                        "label": label,
                        "host": host,
                        "port": rawPort,
                        "reachable": reachable,
                        "state": state,
                        "error": error,
                        "elapsed_ms": elapsedMS
                    ])
                    lock.unlock()
                    group.leave()
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        finish(state: "ready", reachable: true)
                    case let .failed(error):
                        finish(state: "failed", reachable: false, error: error.localizedDescription)
                    case .cancelled:
                        finish(state: "cancelled", reachable: false)
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                    finish(state: "timeout", reachable: false)
                }
            }

            group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
                guard let self else {
                    return
                }
                let sorted = results.sorted { lhs, rhs in
                    let left = String(describing: lhs["label"] ?? "")
                    let right = String(describing: rhs["label"] ?? "")
                    return left < right
                }
                self.uploadControlStatus(
                    [
                        "control": "network-probe",
                        "timeout_ms": timeoutMS,
                        "elapsed_ms": Int(Date().timeIntervalSince(started) * 1000),
                        "target_count": sorted.count,
                        "results": sorted
                    ],
                    endpoint: endpoint,
                    mode: "network-probe"
                )
            }
        }

        private func runLocalNetworkScan(endpoint: String, payload: [String: Any]) {
            let rawPorts = (payload["ports"] as? [Any] ?? []).compactMap { intValue($0) }
            var ports: [Int] = []
            var seenPorts = Set<Int>()
            for port in rawPorts {
                guard port > 0, port <= 65_535, !seenPorts.contains(port) else {
                    continue
                }
                ports.append(port)
                seenPorts.insert(port)
                if ports.count >= 8 {
                    break
                }
            }
            if ports.isEmpty {
                ports = [80, 443, 22, 5000, 5055]
            }

            let timeoutMS = max(300, min(5_000, intValue(payload["timeout_ms"]) ?? 1_200))
            let timeoutSeconds = Double(timeoutMS) / 1000.0
            let maxHosts = max(1, min(128, intValue(payload["max_hosts"]) ?? 64))
            let maxTargets = max(1, min(512, intValue(payload["max_targets"]) ?? maxHosts * ports.count))
            let payloadHosts = Array(stringListValue(payload["hosts"]).prefix(maxHosts))
            let cidr = stringValue(payload["cidr"]) ?? stringValue(payload["network"]) ?? "auto"
            let scanCIDR = cidr.lowercased() == "auto" ? (defaultLocalIPv4CIDR() ?? cidr) : cidr
            let hosts = payloadHosts.isEmpty ? expandIPv4CIDR(scanCIDR, maxHosts: maxHosts) : payloadHosts
            guard !hosts.isEmpty else {
                uploadControlStatus(
                    [
                        "control": "local-network-scan",
                        "requested_cidr": cidr,
                        "cidr": scanCIDR,
                        "ports": ports,
                        "timeout_ms": timeoutMS,
                        "error": "No scan hosts were provided or expanded."
                    ],
                    endpoint: endpoint,
                    mode: "local-network-scan"
                )
                return
            }

            var targets: [(host: String, port: Int)] = []
            for host in hosts {
                for port in ports {
                    targets.append((host: host, port: port))
                    if targets.count >= maxTargets {
                        break
                    }
                }
                if targets.count >= maxTargets {
                    break
                }
            }

            let started = Date()
            let group = DispatchGroup()
            let resultLock = NSLock()
            let semaphore = DispatchSemaphore(value: 32)
            let scannerQueue = DispatchQueue(label: "local.codex.iphone.local-network-scan", attributes: .concurrent)
            var results: [[String: Any]] = []

            for target in targets {
                group.enter()
                scannerQueue.async {
                    semaphore.wait()
                    let targetStarted = Date()
                    let connection = NWConnection(
                        host: NWEndpoint.Host(target.host),
                        port: NWEndpoint.Port(rawValue: UInt16(target.port))!,
                        using: .tcp
                    )
                    let queue = DispatchQueue(label: "local.codex.iphone.local-network-scan.\(UUID().uuidString)")
                    let finishLock = NSLock()
                    var finished = false

                    func finish(state: String, reachable: Bool, error: String = "") {
                        finishLock.lock()
                        if finished {
                            finishLock.unlock()
                            return
                        }
                        finished = true
                        finishLock.unlock()
                        connection.cancel()
                        let elapsedMS = Int(Date().timeIntervalSince(targetStarted) * 1000)
                        resultLock.lock()
                        results.append([
                            "host": target.host,
                            "port": target.port,
                            "reachable": reachable,
                            "state": state,
                            "error": error,
                            "elapsed_ms": elapsedMS
                        ])
                        resultLock.unlock()
                        semaphore.signal()
                        group.leave()
                    }

                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            finish(state: "ready", reachable: true)
                        case let .failed(error):
                            finish(state: "failed", reachable: false, error: error.localizedDescription)
                        case .cancelled:
                            finish(state: "cancelled", reachable: false)
                        default:
                            break
                        }
                    }
                    connection.start(queue: queue)
                    queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                        finish(state: "timeout", reachable: false)
                    }
                }
            }

            group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
                guard let self else {
                    return
                }
                let sorted = results.sorted { lhs, rhs in
                    let leftHost = String(describing: lhs["host"] ?? "")
                    let rightHost = String(describing: rhs["host"] ?? "")
                    if leftHost == rightHost {
                        return (lhs["port"] as? Int ?? 0) < (rhs["port"] as? Int ?? 0)
                    }
                    return leftHost.localizedStandardCompare(rightHost) == .orderedAscending
                }
                let reachable = sorted.filter { ($0["reachable"] as? Bool) == true }
                self.uploadControlStatus(
                    [
                        "control": "local-network-scan",
                        "requested_cidr": cidr,
                        "cidr": scanCIDR,
                        "host_count": hosts.count,
                        "ports": ports,
                        "timeout_ms": timeoutMS,
                        "target_count": sorted.count,
                        "reachable_count": reachable.count,
                        "elapsed_ms": Int(Date().timeIntervalSince(started) * 1000),
                        "results": sorted
                    ],
                    endpoint: endpoint,
                    mode: "local-network-scan"
                )
            }
        }

        private func expandIPv4CIDR(_ cidr: String, maxHosts: Int) -> [String] {
            let trimmed = cidr.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedCIDR = trimmed.lowercased() == "auto" ? (defaultLocalIPv4CIDR() ?? "") : trimmed
            guard !resolvedCIDR.isEmpty else {
                return []
            }
            let parts = resolvedCIDR.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2,
                  let base = ipv4Integer(parts[0]),
                  let prefix = Int(parts[1]),
                  prefix >= 0,
                  prefix <= 32
            else {
                return []
            }
            let mask: UInt32 = prefix == 0 ? 0 : UInt32.max << UInt32(32 - prefix)
            let network = base & mask
            let broadcast = network | ~mask
            let first = prefix >= 31 ? network : network + 1
            let last = prefix >= 31 ? broadcast : broadcast - 1
            guard first <= last else {
                return []
            }
            var hosts: [String] = []
            var current = first
            while current <= last && hosts.count < maxHosts {
                hosts.append(ipv4String(current))
                if current == UInt32.max {
                    break
                }
                current += 1
            }
            return hosts
        }

        private func defaultLocalIPv4CIDR() -> String? {
            guard let address = localIPv4Address(),
                  let value = ipv4Integer(address)
            else {
                return nil
            }
            let network = value & 0xff_ff_ff_00
            return "\(ipv4String(network))/24"
        }

        private func localIPv4Address() -> String? {
            var interfaces: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&interfaces) == 0, let firstInterface = interfaces else {
                return nil
            }
            defer {
                freeifaddrs(interfaces)
            }

            var fallback: String?
            var pointer: UnsafeMutablePointer<ifaddrs>? = firstInterface
            while let currentPointer = pointer {
                defer {
                    pointer = currentPointer.pointee.ifa_next
                }
                let interface = currentPointer.pointee
                guard let addressPointer = interface.ifa_addr,
                      addressPointer.pointee.sa_family == UInt8(AF_INET)
                else {
                    continue
                }
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    addressPointer,
                    socklen_t(addressPointer.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                guard result == 0 else {
                    continue
                }
                let candidate = String(cString: hostname)
                guard !candidate.hasPrefix("127."),
                      !candidate.hasPrefix("169.254."),
                      candidate != "0.0.0.0"
                else {
                    continue
                }
                if name == "en0" {
                    return candidate
                }
                if fallback == nil {
                    fallback = candidate
                }
            }
            return fallback
        }

        private func ipv4Integer(_ address: String) -> UInt32? {
            let parts = address.split(separator: ".")
            guard parts.count == 4 else {
                return nil
            }
            var value: UInt32 = 0
            for part in parts {
                guard let octet = UInt32(part), octet <= 255 else {
                    return nil
                }
                value = (value << 8) | octet
            }
            return value
        }

        private func ipv4String(_ value: UInt32) -> String {
            [
                String((value >> 24) & 0xff),
                String((value >> 16) & 0xff),
                String((value >> 8) & 0xff),
                String(value & 0xff)
            ].joined(separator: ".")
        }

        private func uploadDeviceProfile(endpoint: String) {
            do {
                let device = UIDevice.current
                device.isBatteryMonitoringEnabled = true
                let screen = UIScreen.main
                let bounds = screen.bounds
                let batteryState: String
                switch device.batteryState {
                case .charging:
                    batteryState = "charging"
                case .full:
                    batteryState = "full"
                case .unplugged:
                    batteryState = "unplugged"
                case .unknown:
                    batteryState = "unknown"
                @unknown default:
                    batteryState = "unknown"
                }
                let profile: [String: Any] = [
                    "captured_at": ISO8601DateFormatter().string(from: Date()),
                    "device": [
                        "name": device.name,
                        "model": device.model,
                        "localized_model": device.localizedModel,
                        "system_name": device.systemName,
                        "system_version": device.systemVersion,
                        "identifier_for_vendor": device.identifierForVendor?.uuidString ?? ""
                    ],
                    "battery": [
                        "state": batteryState,
                        "level": device.batteryLevel
                    ],
                    "screen": [
                        "width": bounds.width,
                        "height": bounds.height,
                        "scale": screen.scale,
                        "native_scale": screen.nativeScale,
                        "brightness": screen.brightness
                    ],
                    "locale": [
                        "identifier": Locale.current.identifier,
                        "language": Locale.current.language.languageCode?.identifier ?? "",
                        "region": Locale.current.region?.identifier ?? "",
                        "time_zone": TimeZone.current.identifier
                    ],
                    "app": [
                        "bundle_identifier": Bundle.main.bundleIdentifier ?? "",
                        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                        "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
                    ]
                ]
                let data = try JSONSerialization.data(withJSONObject: profile, options: [.prettyPrinted, .sortedKeys])
                let fileURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CodexIPhone-device-profile-\(UUID().uuidString).json")
                try data.write(to: fileURL, options: .atomic)
                upload(
                    selectedURLs: [fileURL],
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "device-profile",
                    cleanupURLs: [fileURL]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func scanBluetooth(endpoint: String, payload: [String: Any]) {
            guard bluetoothScanToken == nil else {
                finishUpload(["error": "Bluetooth scan is already running."])
                return
            }
            let duration = max(2.0, min(30.0, doubleValue(payload["duration_seconds"] ?? payload["seconds"] ?? payload["text"]) ?? 8.0))
            bluetoothScanEndpoint = endpoint
            bluetoothScanDuration = duration
            bluetoothScanStartedAt = Date()
            bluetoothDiscoveries = [:]
            let token = UUID()
            bluetoothScanToken = token
            if bluetoothCentralManager == nil {
                bluetoothCentralManager = CBCentralManager(delegate: self, queue: .main)
            } else {
                bluetoothCentralManager?.delegate = self
                beginBluetoothScanIfReady(token: token)
            }
        }

        func centralManagerDidUpdateState(_ central: CBCentralManager) {
            guard let token = bluetoothScanToken else {
                return
            }
            beginBluetoothScanIfReady(token: token)
        }

        private func beginBluetoothScanIfReady(token: UUID) {
            guard bluetoothScanToken == token, let central = bluetoothCentralManager else {
                return
            }
            switch central.state {
            case .poweredOn:
                central.scanForPeripherals(
                    withServices: nil,
                    options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + bluetoothScanDuration) { [weak self] in
                    self?.finishBluetoothScan(token: token, error: nil)
                }
            case .unknown, .resetting:
                break
            case .unsupported, .unauthorized, .poweredOff:
                finishBluetoothScan(token: token, error: "Bluetooth is \(bluetoothStateName(central.state)).")
            @unknown default:
                finishBluetoothScan(token: token, error: "Bluetooth state is unknown.")
            }
        }

        func centralManager(
            _ central: CBCentralManager,
            didDiscover peripheral: CBPeripheral,
            advertisementData: [String: Any],
            rssi RSSI: NSNumber
        ) {
            guard bluetoothScanToken != nil else {
                return
            }
            var row = bluetoothDiscoveries[peripheral.identifier] ?? [
                "identifier": peripheral.identifier.uuidString,
                "name": peripheral.name ?? "",
                "first_seen_at": ISO8601DateFormatter().string(from: Date()),
                "seen_count": 0
            ]
            row["last_seen_at"] = ISO8601DateFormatter().string(from: Date())
            row["seen_count"] = (row["seen_count"] as? Int ?? 0) + 1
            row["rssi"] = RSSI.intValue
            row["advertisement"] = bluetoothAdvertisementPayload(advertisementData)
            bluetoothDiscoveries[peripheral.identifier] = row
        }

        private func finishBluetoothScan(token: UUID, error: String?) {
            guard bluetoothScanToken == token else {
                return
            }
            bluetoothCentralManager?.stopScan()
            bluetoothScanToken = nil
            let started = bluetoothScanStartedAt ?? Date()
            let discoveries = bluetoothDiscoveries.values.sorted {
                String(describing: $0["identifier"] ?? "") < String(describing: $1["identifier"] ?? "")
            }
            bluetoothDiscoveries = [:]
            var payload: [String: Any] = [
                "control": "bluetooth-scan",
                "captured_at": ISO8601DateFormatter().string(from: Date()),
                "started_at": ISO8601DateFormatter().string(from: started),
                "duration_seconds": bluetoothScanDuration,
                "elapsed_seconds": Date().timeIntervalSince(started),
                "bluetooth_state": bluetoothStateName(bluetoothCentralManager?.state ?? .unknown),
                "device_count": discoveries.count,
                "devices": discoveries
            ]
            if let error {
                payload["error"] = error
            }
            uploadControlStatus(payload, endpoint: bluetoothScanEndpoint, mode: "bluetooth-scan")
        }

        private func bluetoothAdvertisementPayload(_ advertisementData: [String: Any]) -> [String: Any] {
            var payload: [String: Any] = [:]
            if let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String {
                payload["local_name"] = name
            }
            if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
                payload["service_uuids"] = uuids.map { $0.uuidString }
            }
            if let uuids = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] {
                payload["overflow_service_uuids"] = uuids.map { $0.uuidString }
            }
            if let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data {
                payload["manufacturer_data_base64"] = data.base64EncodedString()
                payload["manufacturer_data_bytes"] = data.count
            }
            if let data = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
                payload["service_data"] = data.map { key, value in
                    [
                        "uuid": key.uuidString,
                        "base64": value.base64EncodedString(),
                        "bytes": value.count
                    ]
                }
            }
            if let txPower = advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber {
                payload["tx_power"] = txPower.intValue
            }
            if let connectable = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber {
                payload["is_connectable"] = connectable.boolValue
            }
            return payload
        }

        private func bluetoothStateName(_ state: CBManagerState) -> String {
            switch state {
            case .unknown:
                return "unknown"
            case .resetting:
                return "resetting"
            case .unsupported:
                return "unsupported"
            case .unauthorized:
                return "unauthorized"
            case .poweredOff:
                return "powered_off"
            case .poweredOn:
                return "powered_on"
            @unknown default:
                return "unknown"
            }
        }

        private func uploadLocationSnapshot(endpoint: String) {
            pendingLocationEndpoint = endpoint
            let manager = locationManager ?? CLLocationManager()
            locationManager = manager
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.distanceFilter = kCLDistanceFilterNone

            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse:
                manager.requestLocation()
            case .denied, .restricted:
                finishUpload(["error": "Location permission is denied or restricted."])
            @unknown default:
                finishUpload(["error": "Location permission state is unknown."])
            }
        }

        private func presentContactPicker(endpoint: String) {
            guard !pickerActive else {
                finishUpload(["error": "A picker is already open."])
                return
            }
            guard let webView,
                  let presenter = topViewController(from: webView.window?.rootViewController) else {
                finishUpload(["error": "Unable to present the contacts picker."])
                return
            }

            pickerActive = true
            uploadEndpoint = endpoint
            uploadMode = "contacts"
            let picker = CNContactPickerViewController()
            picker.delegate = self
            presenter.present(picker, animated: true)
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            pickerActive = false
            finishUpload(["error": "Contacts selection cancelled."])
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            pickerActive = false
            uploadContacts([contact], endpoint: uploadEndpoint)
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            pickerActive = false
            uploadContacts(contacts, endpoint: uploadEndpoint)
        }

        private func uploadContacts(_ contacts: [CNContact], endpoint: String) {
            guard !contacts.isEmpty else {
                finishUpload(["error": "No contacts were selected."])
                return
            }
            do {
                let data = try CNContactVCardSerialization.data(with: contacts)
                let fileURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CodexIPhone-contacts-\(UUID().uuidString).vcf")
                try data.write(to: fileURL, options: .atomic)
                upload(
                    selectedURLs: [fileURL],
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "contacts",
                    cleanupURLs: [fileURL]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func uploadAllContacts(endpoint: String) {
            let contactStore = CNContactStore()
            contactStore.requestAccess(for: .contacts) { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Contacts permission was denied."])
                    return
                }
                do {
                    let request = CNContactFetchRequest(keysToFetch: self.allContactsExportKeys())
                    request.sortOrder = .userDefault
                    var contacts: [CNContact] = []
                    try contactStore.enumerateContacts(with: request) { contact, _ in
                        contacts.append(contact)
                    }
                    let exportURLs = try self.writeContactsExport(contacts)
                    self.upload(
                        selectedURLs: exportURLs,
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "contacts-all",
                        cleanupURLs: exportURLs
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func allContactsExportKeys() -> [CNKeyDescriptor] {
            [
                CNContactVCardSerialization.descriptorForRequiredKeys(),
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactMiddleNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactDepartmentNameKey as CNKeyDescriptor,
                CNContactJobTitleKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactPostalAddressesKey as CNKeyDescriptor,
                CNContactUrlAddressesKey as CNKeyDescriptor,
                CNContactBirthdayKey as CNKeyDescriptor,
                CNContactDatesKey as CNKeyDescriptor,
                CNContactRelationsKey as CNKeyDescriptor,
                CNContactSocialProfilesKey as CNKeyDescriptor,
                CNContactInstantMessageAddressesKey as CNKeyDescriptor,
                CNContactImageDataAvailableKey as CNKeyDescriptor,
                CNContactThumbnailImageDataKey as CNKeyDescriptor
            ]
        }

        private func writeContactsExport(_ contacts: [CNContact]) throws -> [URL] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-contacts-all-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let vcardURL = root.appendingPathComponent("contacts-all.vcf")
            let vcardData = try CNContactVCardSerialization.data(with: contacts)
            try vcardData.write(to: vcardURL, options: .atomic)

            let manifestURL = root.appendingPathComponent("contacts-all-manifest.json")
            let manifest: [String: Any] = [
                "control": "contacts-all",
                "captured_at": ISO8601DateFormatter().string(from: Date()),
                "contact_count": contacts.count,
                "vcard_bytes": vcardData.count,
                "contacts": contacts.map { contact in
                    [
                        "identifier": contact.identifier,
                        "display_name": CNContactFormatter.string(from: contact, style: .fullName) ?? "",
                        "given_name": contact.givenName,
                        "family_name": contact.familyName,
                        "organization": contact.organizationName,
                        "phone_count": contact.phoneNumbers.count,
                        "email_count": contact.emailAddresses.count,
                        "postal_address_count": contact.postalAddresses.count,
                        "url_count": contact.urlAddresses.count,
                        "has_thumbnail": contact.thumbnailImageData != nil
                    ] as [String: Any]
                }
            ]
            let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try manifestData.write(to: manifestURL, options: .atomic)

            return [vcardURL, manifestURL]
        }

        private func addContact(endpoint: String, payload: [String: Any]) {
            let contactStore = CNContactStore()
            contactStore.requestAccess(for: .contacts) { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Contacts permission was denied."])
                    return
                }
                let fullName = self.stringValue(payload["name"]) ?? ""
                let parts = fullName.split(separator: " ", maxSplits: 1).map(String.init)
                let contact = CNMutableContact()
                contact.givenName = self.stringValue(payload["given_name"]) ?? parts.first ?? fullName
                contact.familyName = self.stringValue(payload["family_name"]) ?? (parts.count > 1 ? parts[1] : "")
                contact.organizationName = self.stringValue(payload["organization"]) ?? ""
                contact.note = self.stringValue(payload["note"]) ?? ""
                if let phone = self.stringValue(payload["phone"]) {
                    contact.phoneNumbers = [
                        CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))
                    ]
                }
                if let email = self.stringValue(payload["email"]) {
                    contact.emailAddresses = [
                        CNLabeledValue(label: CNLabelHome, value: email as NSString)
                    ]
                }
                guard !contact.givenName.isEmpty || !contact.familyName.isEmpty || !contact.organizationName.isEmpty else {
                    self.finishUpload(["error": "Contact name was empty."])
                    return
                }
                let saveRequest = CNSaveRequest()
                saveRequest.add(contact, toContainerWithIdentifier: nil)
                do {
                    try contactStore.execute(saveRequest)
                    self.uploadControlStatus(
                        [
                            "control": "add-contact",
                            "given_name": contact.givenName,
                            "family_name": contact.familyName,
                            "organization": contact.organizationName,
                            "phone_count": contact.phoneNumbers.count,
                            "email_count": contact.emailAddresses.count,
                            "contact_identifier": contact.identifier
                        ],
                        endpoint: endpoint,
                        mode: "add-contact"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func updateContact(endpoint: String, payload: [String: Any]) {
            guard let contactID = stringValue(payload["contact_id"]) ?? stringValue(payload["identifier"]) ?? stringValue(payload["id"]) else {
                finishUpload(["error": "Contact identifier is required."])
                return
            }
            let fields = payload["fields"] as? [String: Any] ?? payload
            let editableKeys = ["name", "given_name", "family_name", "phone", "email", "organization", "note"]
            guard editableKeys.contains(where: { fields.keys.contains($0) }) else {
                finishUpload(["error": "At least one editable contact field is required."])
                return
            }
            let contactStore = CNContactStore()
            contactStore.requestAccess(for: .contacts) { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Contacts permission was denied."])
                    return
                }
                do {
                    let contact = try contactStore.unifiedContact(withIdentifier: contactID, keysToFetch: self.contactMutationKeys())
                    guard let mutable = contact.mutableCopy() as? CNMutableContact else {
                        self.finishUpload(["error": "Unable to mutate contact.", "contact_id": contactID])
                        return
                    }
                    self.applyContactFields(fields, to: mutable)
                    let saveRequest = CNSaveRequest()
                    saveRequest.update(mutable)
                    try contactStore.execute(saveRequest)
                    self.uploadControlStatus(
                        [
                            "control": "update-contact",
                            "contact_id": contactID,
                            "given_name": mutable.givenName,
                            "family_name": mutable.familyName,
                            "organization": mutable.organizationName,
                            "phone_count": mutable.phoneNumbers.count,
                            "email_count": mutable.emailAddresses.count,
                            "updated_fields": editableKeys.filter { fields.keys.contains($0) }
                        ],
                        endpoint: endpoint,
                        mode: "update-contact"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription, "contact_id": contactID])
                }
            }
        }

        private func deleteContacts(endpoint: String, payload: [String: Any]) {
            let contactIDs = stringListValue(payload["contact_ids"]).isEmpty
                ? stringListValue(payload["contact_id"] ?? payload["identifier"] ?? payload["id"])
                : stringListValue(payload["contact_ids"])
            guard !contactIDs.isEmpty else {
                finishUpload(["error": "At least one contact identifier is required."])
                return
            }
            let contactStore = CNContactStore()
            contactStore.requestAccess(for: .contacts) { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Contacts permission was denied."])
                    return
                }
                var deleted: [[String: Any]] = []
                var failures: [[String: Any]] = []
                do {
                    let saveRequest = CNSaveRequest()
                    for contactID in contactIDs {
                        do {
                            let contact = try contactStore.unifiedContact(withIdentifier: contactID, keysToFetch: self.contactMutationKeys())
                            guard let mutable = contact.mutableCopy() as? CNMutableContact else {
                                failures.append(["contact_id": contactID, "error": "Unable to mutate contact."])
                                continue
                            }
                            saveRequest.delete(mutable)
                            deleted.append(
                                [
                                    "contact_id": contactID,
                                    "display_name": CNContactFormatter.string(from: contact, style: .fullName) ?? "",
                                    "given_name": contact.givenName,
                                    "family_name": contact.familyName,
                                    "organization": contact.organizationName
                                ]
                            )
                        } catch {
                            failures.append(["contact_id": contactID, "error": error.localizedDescription])
                        }
                    }
                    if deleted.isEmpty {
                        self.finishUpload(
                            [
                                "error": "No contacts were deleted.",
                                "control": "delete-contact",
                                "requested_count": contactIDs.count,
                                "failures": failures
                            ]
                        )
                        return
                    }
                    try contactStore.execute(saveRequest)
                    self.uploadControlStatus(
                        [
                            "control": "delete-contact",
                            "requested_count": contactIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ],
                        endpoint: endpoint,
                        mode: "delete-contact"
                    )
                } catch {
                    self.finishUpload(
                        [
                            "error": error.localizedDescription,
                            "control": "delete-contact",
                            "requested_count": contactIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ]
                    )
                }
            }
        }

        private func contactMutationKeys() -> [CNKeyDescriptor] {
            [
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactNoteKey as CNKeyDescriptor
            ]
        }

        private func applyContactFields(_ fields: [String: Any], to contact: CNMutableContact) {
            if fields.keys.contains("name") {
                let name = stringValue(fields["name"]) ?? ""
                let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
                contact.givenName = parts.first ?? name
                contact.familyName = parts.count > 1 ? parts[1] : ""
            }
            if fields.keys.contains("given_name") {
                contact.givenName = stringValue(fields["given_name"]) ?? ""
            }
            if fields.keys.contains("family_name") {
                contact.familyName = stringValue(fields["family_name"]) ?? ""
            }
            if fields.keys.contains("organization") {
                contact.organizationName = stringValue(fields["organization"]) ?? ""
            }
            if fields.keys.contains("note") {
                contact.note = stringValue(fields["note"]) ?? ""
            }
            if fields.keys.contains("phone") {
                if let phone = stringValue(fields["phone"]) {
                    contact.phoneNumbers = [
                        CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))
                    ]
                } else {
                    contact.phoneNumbers = []
                }
            }
            if fields.keys.contains("email") {
                if let email = stringValue(fields["email"]) {
                    contact.emailAddresses = [
                        CNLabeledValue(label: CNLabelHome, value: email as NSString)
                    ]
                } else {
                    contact.emailAddresses = []
                }
            }
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            switch manager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                manager.requestLocation()
            case .denied, .restricted:
                finishUpload(["error": "Location permission is denied or restricted."])
            case .notDetermined:
                break
            @unknown default:
                finishUpload(["error": "Location permission state is unknown."])
            }
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
            guard let location = locations.last else {
                finishUpload(["error": "No location fix was returned."])
                return
            }
            uploadLocation(location, endpoint: pendingLocationEndpoint)
        }

        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
            finishUpload(["error": error.localizedDescription])
        }

        private func uploadLocation(_ location: CLLocation, endpoint: String) {
            do {
                let payload: [String: Any] = [
                    "captured_at": ISO8601DateFormatter().string(from: Date()),
                    "coordinate": [
                        "latitude": location.coordinate.latitude,
                        "longitude": location.coordinate.longitude
                    ],
                    "accuracy": [
                        "horizontal_meters": location.horizontalAccuracy,
                        "vertical_meters": location.verticalAccuracy
                    ],
                    "altitude_meters": location.altitude,
                    "speed_meters_per_second": location.speed,
                    "course_degrees": location.course,
                    "timestamp": ISO8601DateFormatter().string(from: location.timestamp)
                ]
                let fileURL = try writeTemporaryJSON(payload, prefix: "location")
                upload(
                    selectedURLs: [fileURL],
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "location",
                    cleanupURLs: [fileURL]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func captureMicrophone(endpoint: String) {
            if let recorder = audioRecorder, recorder.isRecording {
                finishUpload(["error": "Audio capture is already running."])
                return
            }
            requestMicrophonePermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else {
                        return
                    }
                    guard granted else {
                        self.finishUpload(["error": "Microphone permission was denied."])
                        return
                    }
                    self.startAudioCapture(endpoint: endpoint)
                }
            }
        }

        private func requestMicrophonePermission(_ completion: @escaping (Bool) -> Void) {
            if #available(iOS 17.0, *) {
                AVAudioApplication.requestRecordPermission(completionHandler: completion)
            } else {
                AVAudioSession.sharedInstance().requestRecordPermission(completion)
            }
        }

        private func startAudioCapture(endpoint: String) {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                try session.setActive(true)
                let fileURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("CodexIPhone-microphone-\(UUID().uuidString).m4a")
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
                let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
                recorder.delegate = self
                recorder.prepareToRecord()
                guard recorder.record() else {
                    finishUpload(["error": "Audio capture could not start."])
                    return
                }
                audioRecorder = recorder
                DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self, weak recorder] in
                    guard let self,
                          let recorder,
                          recorder.isRecording else {
                        return
                    }
                    recorder.stop()
                    try? AVAudioSession.sharedInstance().setActive(false)
                    self.audioRecorder = nil
                    self.upload(
                        selectedURLs: [fileURL],
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "microphone",
                        cleanupURLs: [fileURL]
                    )
                }
            } catch {
                try? AVAudioSession.sharedInstance().setActive(false)
                finishUpload(["error": error.localizedDescription])
            }
        }

        func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
            audioRecorder = nil
            try? AVAudioSession.sharedInstance().setActive(false)
            finishUpload(["error": error?.localizedDescription ?? "Audio capture failed."])
        }

        func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            if player === audioPlayer {
                audioPlayer = nil
            }
            if let cleanup = audioPlaybackCleanupURL {
                try? FileManager.default.removeItem(at: cleanup)
                audioPlaybackCleanupURL = nil
            }
            try? AVAudioSession.sharedInstance().setActive(false)
        }

        func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
            if player === audioPlayer {
                audioPlayer = nil
            }
            if let cleanup = audioPlaybackCleanupURL {
                try? FileManager.default.removeItem(at: cleanup)
                audioPlaybackCleanupURL = nil
            }
            try? AVAudioSession.sharedInstance().setActive(false)
            finishUpload(["error": error?.localizedDescription ?? "Audio playback failed."])
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            var payload = speechPayload
            payload["finished"] = true
            uploadControlStatus(payload, endpoint: speechEndpoint, mode: "speak-text")
            speechPayload = [:]
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            if !speechPayload.isEmpty {
                var payload = speechPayload
                payload["cancelled"] = true
                uploadControlStatus(payload, endpoint: speechEndpoint, mode: "speak-text")
                speechPayload = [:]
            }
        }

        private func uploadSensorSnapshot(endpoint: String) {
            let manager = CMMotionManager()
            motionManager = manager
            manager.accelerometerUpdateInterval = 0.1
            manager.gyroUpdateInterval = 0.1
            manager.deviceMotionUpdateInterval = 0.1

            let startedAt = Date()
            let lock = NSLock()
            var samples: [[String: Any]] = []
            var availability: [String: Bool] = [
                "accelerometer": manager.isAccelerometerAvailable,
                "gyroscope": manager.isGyroAvailable,
                "device_motion": manager.isDeviceMotionAvailable
            ]

            if manager.isAccelerometerAvailable {
                manager.startAccelerometerUpdates(to: motionQueue) { data, error in
                    guard let data else {
                        if error != nil {
                            lock.lock()
                            availability["accelerometer"] = false
                            lock.unlock()
                        }
                        return
                    }
                    let row: [String: Any] = [
                        "kind": "accelerometer",
                        "t": Date().timeIntervalSince(startedAt),
                        "x": data.acceleration.x,
                        "y": data.acceleration.y,
                        "z": data.acceleration.z
                    ]
                    lock.lock()
                    samples.append(row)
                    lock.unlock()
                }
            }

            if manager.isGyroAvailable {
                manager.startGyroUpdates(to: motionQueue) { data, error in
                    guard let data else {
                        if error != nil {
                            lock.lock()
                            availability["gyroscope"] = false
                            lock.unlock()
                        }
                        return
                    }
                    let row: [String: Any] = [
                        "kind": "gyroscope",
                        "t": Date().timeIntervalSince(startedAt),
                        "x": data.rotationRate.x,
                        "y": data.rotationRate.y,
                        "z": data.rotationRate.z
                    ]
                    lock.lock()
                    samples.append(row)
                    lock.unlock()
                }
            }

            if manager.isDeviceMotionAvailable {
                manager.startDeviceMotionUpdates(to: motionQueue) { data, error in
                    guard let data else {
                        if error != nil {
                            lock.lock()
                            availability["device_motion"] = false
                            lock.unlock()
                        }
                        return
                    }
                    let row: [String: Any] = [
                        "kind": "device_motion",
                        "t": Date().timeIntervalSince(startedAt),
                        "attitude": [
                            "roll": data.attitude.roll,
                            "pitch": data.attitude.pitch,
                            "yaw": data.attitude.yaw
                        ],
                        "gravity": [
                            "x": data.gravity.x,
                            "y": data.gravity.y,
                            "z": data.gravity.z
                        ],
                        "user_acceleration": [
                            "x": data.userAcceleration.x,
                            "y": data.userAcceleration.y,
                            "z": data.userAcceleration.z
                        ],
                        "rotation_rate": [
                            "x": data.rotationRate.x,
                            "y": data.rotationRate.y,
                            "z": data.rotationRate.z
                        ]
                    ]
                    lock.lock()
                    samples.append(row)
                    lock.unlock()
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak manager] in
                guard let self,
                      let manager else {
                    return
                }
                manager.stopAccelerometerUpdates()
                manager.stopGyroUpdates()
                manager.stopDeviceMotionUpdates()
                lock.lock()
                let capturedSamples = samples
                let capturedAvailability = availability
                lock.unlock()
                do {
                    let payload: [String: Any] = [
                        "captured_at": ISO8601DateFormatter().string(from: Date()),
                        "duration_seconds": Date().timeIntervalSince(startedAt),
                        "availability": capturedAvailability,
                        "sample_count": capturedSamples.count,
                        "samples": capturedSamples
                    ]
                    let fileURL = try self.writeTemporaryJSON(payload, prefix: "sensors")
                    self.upload(
                        selectedURLs: [fileURL],
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "sensors",
                        cleanupURLs: [fileURL]
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func uploadCalendarSnapshot(endpoint: String) {
            requestCalendarAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Calendar access was denied."])
                    return
                }
                do {
                    let now = Date()
                    let start = Calendar.current.date(byAdding: .day, value: -90, to: now) ?? now
                    let end = Calendar.current.date(byAdding: .day, value: 365, to: now) ?? now
                    let calendars = self.eventStore.calendars(for: .event)
                    let predicate = self.eventStore.predicateForEvents(withStart: start, end: end, calendars: calendars)
                    let events = self.eventStore.events(matching: predicate)
                        .sorted { $0.startDate < $1.startDate }
                    let payload: [String: Any] = [
                        "captured_at": ISO8601DateFormatter().string(from: Date()),
                        "window": [
                            "start": self.isoString(start),
                            "end": self.isoString(end)
                        ],
                        "calendar_count": calendars.count,
                        "event_count": events.count,
                        "calendars": calendars.map { self.calendarPayload($0) },
                        "events": events.map { self.eventPayload($0) }
                    ]
                    let fileURL = try self.writeTemporaryJSON(payload, prefix: "calendar")
                    self.upload(
                        selectedURLs: [fileURL],
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "calendar",
                        cleanupURLs: [fileURL]
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func requestCalendarAccess(_ completion: @escaping (Bool, Error?) -> Void) {
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToEvents(completion: completion)
            } else {
                eventStore.requestAccess(to: .event, completion: completion)
            }
        }

        private func addCalendarEvent(endpoint: String, payload: [String: Any]) {
            requestCalendarAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Calendar access was denied."])
                    return
                }
                guard let calendar = self.eventStore.defaultCalendarForNewEvents else {
                    self.finishUpload(["error": "No default calendar is available for new events."])
                    return
                }
                let title = self.stringValue(payload["title"]) ?? "Codex event"
                let start = self.dateValue(payload["start"]) ?? Date()
                let end = self.dateValue(payload["end"]) ?? Calendar.current.date(byAdding: .hour, value: 1, to: start) ?? start.addingTimeInterval(3600)
                let event = EKEvent(eventStore: self.eventStore)
                event.calendar = calendar
                event.title = title
                event.notes = self.stringValue(payload["notes"])
                event.location = self.stringValue(payload["location"])
                event.startDate = start
                event.endDate = max(end, start.addingTimeInterval(60))
                do {
                    try self.eventStore.save(event, span: .thisEvent, commit: true)
                    self.uploadControlStatus(
                        [
                            "control": "add-calendar-event",
                            "title": event.title ?? "",
                            "calendar": calendar.title,
                            "start": self.isoString(event.startDate),
                            "end": self.isoString(event.endDate),
                            "event_identifier": event.eventIdentifier ?? ""
                        ],
                        endpoint: endpoint,
                        mode: "add-calendar-event"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func uploadRemindersSnapshot(endpoint: String) {
            requestReminderAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Reminders access was denied."])
                    return
                }
                let calendars = self.eventStore.calendars(for: .reminder)
                let predicate = self.eventStore.predicateForReminders(in: calendars)
                self.eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
                    guard let self else {
                        return
                    }
                    do {
                        let rows = (reminders ?? []).sorted { lhs, rhs in
                            (lhs.dueDateComponents?.date ?? .distantFuture) < (rhs.dueDateComponents?.date ?? .distantFuture)
                        }
                        let payload: [String: Any] = [
                            "captured_at": ISO8601DateFormatter().string(from: Date()),
                            "calendar_count": calendars.count,
                            "reminder_count": rows.count,
                            "calendars": calendars.map { self.calendarPayload($0) },
                            "reminders": rows.map { self.reminderPayload($0) }
                        ]
                        let fileURL = try self.writeTemporaryJSON(payload, prefix: "reminders")
                        self.upload(
                            selectedURLs: [fileURL],
                            token: self.storedUploadToken(),
                            endpoint: endpoint,
                            mode: "reminders",
                            cleanupURLs: [fileURL]
                        )
                    } catch {
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func requestReminderAccess(_ completion: @escaping (Bool, Error?) -> Void) {
            if #available(iOS 17.0, *) {
                eventStore.requestFullAccessToReminders(completion: completion)
            } else {
                eventStore.requestAccess(to: .reminder, completion: completion)
            }
        }

        private func addReminder(endpoint: String, payload: [String: Any]) {
            requestReminderAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Reminders access was denied."])
                    return
                }
                guard let calendar = self.eventStore.defaultCalendarForNewReminders() else {
                    self.finishUpload(["error": "No default reminder list is available."])
                    return
                }
                let reminder = EKReminder(eventStore: self.eventStore)
                reminder.calendar = calendar
                reminder.title = self.stringValue(payload["title"]) ?? "Codex reminder"
                reminder.notes = self.stringValue(payload["notes"])
                if let due = self.dateValue(payload["due"]) {
                    reminder.dueDateComponents = Calendar.current.dateComponents(
                        [.calendar, .timeZone, .year, .month, .day, .hour, .minute],
                        from: due
                    )
                }
                do {
                    try self.eventStore.save(reminder, commit: true)
                    self.uploadControlStatus(
                        [
                            "control": "add-reminder",
                            "title": reminder.title ?? "",
                            "calendar": calendar.title,
                            "due": self.isoString(reminder.dueDateComponents?.date),
                            "reminder_identifier": reminder.calendarItemIdentifier
                        ],
                        endpoint: endpoint,
                        mode: "add-reminder"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func updateCalendarEvent(endpoint: String, payload: [String: Any]) {
            guard let eventID = stringValue(payload["event_id"]) ?? stringValue(payload["event_identifier"]) ?? stringValue(payload["calendar_item_id"]) ?? stringValue(payload["id"]) else {
                finishUpload(["error": "Event identifier is required."])
                return
            }
            let fields = payload["fields"] as? [String: Any] ?? payload
            let editableKeys = ["title", "notes", "location", "start", "end", "all_day"]
            guard editableKeys.contains(where: { fields.keys.contains($0) }) else {
                finishUpload(["error": "At least one editable event field is required."])
                return
            }
            requestCalendarAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Calendar access was denied."])
                    return
                }
                guard let event = self.eventStore.event(withIdentifier: eventID) else {
                    self.finishUpload(["error": "Calendar event was not found.", "event_id": eventID])
                    return
                }
                if fields.keys.contains("title") {
                    event.title = self.stringValue(fields["title"]) ?? ""
                }
                if fields.keys.contains("notes") {
                    event.notes = self.stringValue(fields["notes"])
                }
                if fields.keys.contains("location") {
                    event.location = self.stringValue(fields["location"])
                }
                if let start = self.dateValue(fields["start"]) {
                    event.startDate = start
                }
                if let end = self.dateValue(fields["end"]) {
                    event.endDate = max(end, event.startDate.addingTimeInterval(60))
                }
                if fields.keys.contains("all_day") {
                    event.isAllDay = self.boolValue(fields["all_day"]) ?? false
                }
                if event.endDate < event.startDate {
                    event.endDate = event.startDate.addingTimeInterval(60)
                }
                do {
                    try self.eventStore.save(event, span: .thisEvent, commit: true)
                    self.uploadControlStatus(
                        [
                            "control": "update-calendar-event",
                            "event_id": eventID,
                            "event_identifier": event.eventIdentifier ?? "",
                            "calendar_item_identifier": event.calendarItemIdentifier,
                            "title": event.title ?? "",
                            "start": self.isoString(event.startDate),
                            "end": self.isoString(event.endDate),
                            "updated_fields": editableKeys.filter { fields.keys.contains($0) }
                        ],
                        endpoint: endpoint,
                        mode: "update-calendar-event"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription, "event_id": eventID])
                }
            }
        }

        private func deleteCalendarEvents(endpoint: String, payload: [String: Any]) {
            let eventIDs = stringListValue(payload["event_ids"]).isEmpty
                ? stringListValue(payload["event_id"] ?? payload["event_identifier"] ?? payload["calendar_item_id"] ?? payload["id"])
                : stringListValue(payload["event_ids"])
            guard !eventIDs.isEmpty else {
                finishUpload(["error": "At least one event identifier is required."])
                return
            }
            requestCalendarAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Calendar access was denied."])
                    return
                }
                var deleted: [[String: Any]] = []
                var failures: [[String: Any]] = []
                do {
                    for eventID in eventIDs {
                        guard let event = self.eventStore.event(withIdentifier: eventID) else {
                            failures.append(["event_id": eventID, "error": "Calendar event was not found."])
                            continue
                        }
                        let summary: [String: Any] = [
                            "event_id": eventID,
                            "event_identifier": event.eventIdentifier ?? "",
                            "calendar_item_identifier": event.calendarItemIdentifier,
                            "title": event.title ?? "",
                            "calendar": event.calendar.title,
                            "start": self.isoString(event.startDate),
                            "end": self.isoString(event.endDate)
                        ]
                        try self.eventStore.remove(event, span: .thisEvent, commit: false)
                        deleted.append(summary)
                    }
                    guard !deleted.isEmpty else {
                        self.finishUpload(
                            [
                                "error": "No calendar events were deleted.",
                                "control": "delete-calendar-event",
                                "requested_count": eventIDs.count,
                                "failures": failures
                            ]
                        )
                        return
                    }
                    try self.eventStore.commit()
                    self.uploadControlStatus(
                        [
                            "control": "delete-calendar-event",
                            "requested_count": eventIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ],
                        endpoint: endpoint,
                        mode: "delete-calendar-event"
                    )
                } catch {
                    self.finishUpload(
                        [
                            "error": error.localizedDescription,
                            "control": "delete-calendar-event",
                            "requested_count": eventIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ]
                    )
                }
            }
        }

        private func updateReminder(endpoint: String, payload: [String: Any]) {
            guard let reminderID = stringValue(payload["reminder_id"]) ?? stringValue(payload["reminder_identifier"]) ?? stringValue(payload["calendar_item_id"]) ?? stringValue(payload["id"]) else {
                finishUpload(["error": "Reminder identifier is required."])
                return
            }
            let fields = payload["fields"] as? [String: Any] ?? payload
            let editableKeys = ["title", "notes", "due", "completed", "priority"]
            guard editableKeys.contains(where: { fields.keys.contains($0) }) else {
                finishUpload(["error": "At least one editable reminder field is required."])
                return
            }
            requestReminderAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Reminders access was denied."])
                    return
                }
                guard let reminder = self.eventStore.calendarItem(withIdentifier: reminderID) as? EKReminder else {
                    self.finishUpload(["error": "Reminder was not found.", "reminder_id": reminderID])
                    return
                }
                if fields.keys.contains("title") {
                    reminder.title = self.stringValue(fields["title"]) ?? ""
                }
                if fields.keys.contains("notes") {
                    reminder.notes = self.stringValue(fields["notes"])
                }
                if let due = self.dateValue(fields["due"]) {
                    reminder.dueDateComponents = Calendar.current.dateComponents(
                        [.calendar, .timeZone, .year, .month, .day, .hour, .minute],
                        from: due
                    )
                } else if fields.keys.contains("due") {
                    reminder.dueDateComponents = nil
                }
                if fields.keys.contains("completed"), let completed = self.boolValue(fields["completed"]) {
                    reminder.isCompleted = completed
                    reminder.completionDate = completed ? Date() : nil
                }
                if fields.keys.contains("priority") {
                    reminder.priority = self.intValue(fields["priority"]) ?? 0
                }
                do {
                    try self.eventStore.save(reminder, commit: true)
                    self.uploadControlStatus(
                        [
                            "control": "update-reminder",
                            "reminder_id": reminderID,
                            "reminder_identifier": reminder.calendarItemIdentifier,
                            "title": reminder.title ?? "",
                            "due": self.isoString(reminder.dueDateComponents?.date),
                            "completed": reminder.isCompleted,
                            "updated_fields": editableKeys.filter { fields.keys.contains($0) }
                        ],
                        endpoint: endpoint,
                        mode: "update-reminder"
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription, "reminder_id": reminderID])
                }
            }
        }

        private func deleteReminders(endpoint: String, payload: [String: Any]) {
            let reminderIDs = stringListValue(payload["reminder_ids"]).isEmpty
                ? stringListValue(payload["reminder_id"] ?? payload["reminder_identifier"] ?? payload["calendar_item_id"] ?? payload["id"])
                : stringListValue(payload["reminder_ids"])
            guard !reminderIDs.isEmpty else {
                finishUpload(["error": "At least one reminder identifier is required."])
                return
            }
            requestReminderAccess { [weak self] granted, error in
                guard let self else {
                    return
                }
                if let error {
                    self.finishUpload(["error": error.localizedDescription])
                    return
                }
                guard granted else {
                    self.finishUpload(["error": "Reminders access was denied."])
                    return
                }
                var deleted: [[String: Any]] = []
                var failures: [[String: Any]] = []
                do {
                    for reminderID in reminderIDs {
                        guard let reminder = self.eventStore.calendarItem(withIdentifier: reminderID) as? EKReminder else {
                            failures.append(["reminder_id": reminderID, "error": "Reminder was not found."])
                            continue
                        }
                        let summary: [String: Any] = [
                            "reminder_id": reminderID,
                            "reminder_identifier": reminder.calendarItemIdentifier,
                            "title": reminder.title ?? "",
                            "calendar": reminder.calendar.title,
                            "completed": reminder.isCompleted,
                            "due": self.isoString(reminder.dueDateComponents?.date)
                        ]
                        try self.eventStore.remove(reminder, commit: false)
                        deleted.append(summary)
                    }
                    guard !deleted.isEmpty else {
                        self.finishUpload(
                            [
                                "error": "No reminders were deleted.",
                                "control": "delete-reminder",
                                "requested_count": reminderIDs.count,
                                "failures": failures
                            ]
                        )
                        return
                    }
                    try self.eventStore.commit()
                    self.uploadControlStatus(
                        [
                            "control": "delete-reminder",
                            "requested_count": reminderIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ],
                        endpoint: endpoint,
                        mode: "delete-reminder"
                    )
                } catch {
                    self.finishUpload(
                        [
                            "error": error.localizedDescription,
                            "control": "delete-reminder",
                            "requested_count": reminderIDs.count,
                            "deleted_count": deleted.count,
                            "deleted": deleted,
                            "failures": failures
                        ]
                    )
                }
            }
        }

        private func calendarPayload(_ calendar: EKCalendar) -> [String: Any] {
            [
                "title": calendar.title,
                "source": calendar.source.title,
                "type": calendar.type.rawValue,
                "allows_content_modifications": calendar.allowsContentModifications
            ]
        }

        private func eventPayload(_ event: EKEvent) -> [String: Any] {
            [
                "event_identifier": event.eventIdentifier ?? "",
                "calendar_item_identifier": event.calendarItemIdentifier,
                "title": event.title ?? "",
                "calendar": event.calendar.title,
                "start": isoString(event.startDate),
                "end": isoString(event.endDate),
                "all_day": event.isAllDay,
                "location": event.location ?? "",
                "notes": event.notes ?? "",
                "url": event.url?.absoluteString ?? "",
                "availability": event.availability.rawValue,
                "attendees": (event.attendees ?? []).map { participantPayload($0) },
                "alarms": (event.alarms ?? []).map { alarmPayload($0) }
            ]
        }

        private func reminderPayload(_ reminder: EKReminder) -> [String: Any] {
            var payload: [String: Any] = [
                "reminder_identifier": reminder.calendarItemIdentifier,
                "calendar_item_identifier": reminder.calendarItemIdentifier,
                "title": reminder.title ?? "",
                "calendar": reminder.calendar.title,
                "notes": reminder.notes ?? "",
                "priority": reminder.priority,
                "completed": reminder.isCompleted,
                "completion_date": isoString(reminder.completionDate),
                "alarms": (reminder.alarms ?? []).map { alarmPayload($0) }
            ]
            if let due = dateComponentsPayload(reminder.dueDateComponents) {
                payload["due"] = due
            }
            if let start = dateComponentsPayload(reminder.startDateComponents) {
                payload["start"] = start
            }
            return payload
        }

        private func participantPayload(_ participant: EKParticipant) -> [String: Any] {
            [
                "name": participant.name ?? "",
                "url": participant.url.absoluteString,
                "role": participant.participantRole.rawValue,
                "type": participant.participantType.rawValue,
                "status": participant.participantStatus.rawValue
            ]
        }

        private func alarmPayload(_ alarm: EKAlarm) -> [String: Any] {
            [
                "absolute_date": isoString(alarm.absoluteDate),
                "relative_offset": alarm.relativeOffset
            ]
        }

        private func dateComponentsPayload(_ components: DateComponents?) -> [String: Any]? {
            guard let components else {
                return nil
            }
            var payload: [String: Any] = [:]
            if let date = components.date {
                payload["date"] = isoString(date)
            }
            if let year = components.year { payload["year"] = year }
            if let month = components.month { payload["month"] = month }
            if let day = components.day { payload["day"] = day }
            if let hour = components.hour { payload["hour"] = hour }
            if let minute = components.minute { payload["minute"] = minute }
            if let timeZone = components.timeZone { payload["time_zone"] = timeZone.identifier }
            return payload
        }

        private func isoString(_ date: Date?) -> String {
            guard let date else {
                return ""
            }
            return ISO8601DateFormatter().string(from: date)
        }

        private func dateValue(_ value: Any?) -> Date? {
            guard let text = stringValue(value) else {
                return nil
            }
            let isoFormatter = ISO8601DateFormatter()
            if let date = isoFormatter.date(from: text) {
                return date
            }
            let fallback = DateFormatter()
            fallback.locale = Locale(identifier: "en_US_POSIX")
            fallback.dateFormat = "yyyy-MM-dd HH:mm"
            if let date = fallback.date(from: text) {
                return date
            }
            fallback.dateFormat = "yyyy-MM-dd"
            return fallback.date(from: text)
        }

        private func toggleTorch(endpoint: String) {
            guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else {
                finishUpload(["error": "Torch is not available on this device."])
                return
            }
            do {
                try device.lockForConfiguration()
                if device.torchMode == .on {
                    device.torchMode = .off
                } else {
                    try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                }
                let enabled = device.torchMode == .on
                device.unlockForConfiguration()
                uploadControlStatus(
                    [
                        "control": "torch",
                        "enabled": enabled,
                        "torch_available": device.hasTorch
                    ],
                    endpoint: endpoint,
                    mode: "torch-control"
                )
            } catch {
                do {
                    try device.lockForConfiguration()
                    device.torchMode = .off
                    device.unlockForConfiguration()
                } catch {
                    // Best effort only; the original torch error is reported below.
                }
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func toggleKeepAwake(endpoint: String) {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                UIApplication.shared.isIdleTimerDisabled.toggle()
                self.uploadControlStatus(
                    [
                        "control": "keep-awake",
                        "enabled": UIApplication.shared.isIdleTimerDisabled
                    ],
                    endpoint: endpoint,
                    mode: "keep-awake-control"
                )
            }
        }

        private func toggleBrightness(endpoint: String) {
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                let screen = UIScreen.main
                let previous = Double(screen.brightness)
                let restored: Bool
                if let original = self.originalBrightness {
                    screen.brightness = original
                    self.originalBrightness = nil
                    restored = true
                } else {
                    self.originalBrightness = screen.brightness
                    screen.brightness = 1.0
                    restored = false
                }
                self.uploadControlStatus(
                    [
                        "control": "brightness",
                        "previous": previous,
                        "current": Double(screen.brightness),
                        "restored": restored
                    ],
                    endpoint: endpoint,
                    mode: "brightness-control"
                )
            }
        }

        private func uploadControlStatus(_ payload: [String: Any], endpoint: String, mode: String) {
            do {
                var enriched = payload
                enriched["captured_at"] = ISO8601DateFormatter().string(from: Date())
                let fileURL = try writeTemporaryJSON(enriched, prefix: mode)
                upload(
                    selectedURLs: [fileURL],
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: mode,
                    cleanupURLs: [fileURL]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            pickerActive = false
            finishUpload(["error": "Selection cancelled."])
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            pickerActive = false
            let token = uploadToken
            let endpoint = uploadEndpoint
            let mode = uploadMode
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    return
                }
                let cacheWarnings = self.cacheSelectedItems(urls, mode: mode)
                self.upload(
                    selectedURLs: urls,
                    token: token,
                    endpoint: endpoint,
                    mode: mode,
                    preflightWarnings: cacheWarnings
                )
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            pickerActive = false
            picker.dismiss(animated: true) { [weak self] in
                self?.finishUpload(["error": "Camera capture cancelled."])
            }
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            pickerActive = false
            picker.dismiss(animated: true)
            do {
                if let mediaType = info[.mediaType] as? String,
                   mediaType == UTType.movie.identifier,
                   let mediaURL = info[.mediaURL] as? URL {
                    let fileURL = try copyTemporaryMediaFile(mediaURL, prefix: "video-capture", fallbackExtension: "mov")
                    upload(
                        selectedURLs: [fileURL],
                        token: storedUploadToken(),
                        endpoint: uploadEndpoint,
                        mode: "video",
                        cleanupURLs: [fileURL]
                    )
                } else if let image = info[.originalImage] as? UIImage {
                    let fileURL = try writeTemporaryImage(image, prefix: "camera-capture")
                    upload(
                        selectedURLs: [fileURL],
                        token: storedUploadToken(),
                        endpoint: uploadEndpoint,
                        mode: "camera",
                        cleanupURLs: [fileURL]
                    )
                } else {
                    finishUpload(["error": "Camera did not return a usable image or video."])
                }
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            pickerActive = false
            controller.dismiss(animated: true) { [weak self] in
                self?.finishUpload(["error": "Document scan cancelled."])
            }
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            pickerActive = false
            controller.dismiss(animated: true) { [weak self] in
                self?.finishUpload(["error": error.localizedDescription])
            }
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            pickerActive = false
            controller.dismiss(animated: true)
            guard scan.pageCount > 0 else {
                finishUpload(["error": "Document scanner did not return any pages."])
                return
            }
            do {
                var pageURLs: [URL] = []
                for pageIndex in 0..<scan.pageCount {
                    let image = scan.imageOfPage(at: pageIndex)
                    let pageURL = try writeTemporaryImage(image, prefix: "document-scan-page-\(pageIndex + 1)")
                    pageURLs.append(pageURL)
                }
                upload(
                    selectedURLs: pageURLs,
                    token: storedUploadToken(),
                    endpoint: uploadEndpoint,
                    mode: "document-scan",
                    cleanupURLs: pageURLs
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            pickerActive = false
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                finishUpload(["error": "Photo library selection cancelled."])
                return
            }
            importPhotoPickerResults(results, endpoint: uploadEndpoint)
        }

        private func importPhotoPickerResults(_ results: [PHPickerResult], endpoint: String) {
            let token = storedUploadToken()
            let group = DispatchGroup()
            let lock = NSLock()
            var importedURLs: [URL] = []
            var warnings: [UploadWarning] = []

            for (index, result) in results.enumerated() {
                let provider = result.itemProvider
                guard let typeIdentifier = preferredTypeIdentifier(for: provider) else {
                    warnings.append(UploadWarning(path: provider.suggestedName ?? "photo-\(index + 1)", reason: "No readable file representation is available."))
                    continue
                }

                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] fileURL, error in
                    defer {
                        group.leave()
                    }
                    guard let self else {
                        return
                    }
                    if let error {
                        lock.lock()
                        warnings.append(UploadWarning(path: provider.suggestedName ?? "photo-\(index + 1)", reason: error.localizedDescription))
                        lock.unlock()
                        return
                    }
                    guard let fileURL else {
                        lock.lock()
                        warnings.append(UploadWarning(path: provider.suggestedName ?? "photo-\(index + 1)", reason: "Picker returned no file URL."))
                        lock.unlock()
                        return
                    }
                    do {
                        let copiedURL = try self.copyPickedProviderFile(
                            fileURL,
                            provider: provider,
                            index: index,
                            typeIdentifier: typeIdentifier
                        )
                        lock.lock()
                        importedURLs.append(copiedURL)
                        lock.unlock()
                    } catch {
                        lock.lock()
                        warnings.append(UploadWarning(path: provider.suggestedName ?? "photo-\(index + 1)", reason: error.localizedDescription))
                        lock.unlock()
                    }
                }
            }

            group.notify(queue: .global(qos: .userInitiated)) { [weak self] in
                guard let self else {
                    return
                }
                guard !importedURLs.isEmpty else {
                    self.finishUpload(
                        [
                            "error": "No readable photo library items were selected.",
                            "warnings": warnings.map { $0.dictionary }
                        ]
                    )
                    return
                }
                self.upload(
                    selectedURLs: importedURLs,
                    token: token,
                    endpoint: endpoint,
                    mode: "photo-library",
                    preflightWarnings: warnings,
                    cleanupURLs: importedURLs
                )
            }
        }

        private func preferredTypeIdentifier(for provider: NSItemProvider) -> String? {
            let preferred = [
                UTType.movie.identifier,
                UTType.video.identifier,
                UTType.image.identifier,
                UTType.jpeg.identifier,
                UTType.png.identifier,
                UTType.heic.identifier,
                UTType.item.identifier
            ]
            return preferred.first { provider.hasItemConformingToTypeIdentifier($0) }
                ?? provider.registeredTypeIdentifiers.first
        }

        private func copyPickedProviderFile(
            _ fileURL: URL,
            provider: NSItemProvider,
            index: Int,
            typeIdentifier: String
        ) throws -> URL {
            let fileExtension = fileURL.pathExtension.isEmpty
                ? (UTType(typeIdentifier)?.preferredFilenameExtension ?? "dat")
                : fileURL.pathExtension
            let baseName = provider.suggestedName?.isEmpty == false ? provider.suggestedName! : "photo-library-\(index + 1)"
            let safeName = safeCacheName(baseName)
            let filename = safeName.lowercased().hasSuffix(".\(fileExtension.lowercased())")
                ? safeName
                : "\(safeName).\(fileExtension)"
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexPhotoLibrary-\(UUID().uuidString)-\(filename)")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: fileURL, to: destination)
            return destination
        }

        private func writeTemporaryImage(_ image: UIImage, prefix: String) throws -> URL {
            guard let data = image.jpegData(compressionQuality: 0.92) else {
                throw NSError(
                    domain: NSCocoaErrorDomain,
                    code: CocoaError.Code.fileWriteUnknown.rawValue,
                    userInfo: [NSLocalizedDescriptionKey: "Could not encode image data."]
                )
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-\(prefix)-\(UUID().uuidString).jpg")
            try data.write(to: url, options: .atomic)
            return url
        }

        private func copyTemporaryMediaFile(_ sourceURL: URL, prefix: String, fallbackExtension: String) throws -> URL {
            let fileExtension = sourceURL.pathExtension.isEmpty ? fallbackExtension : sourceURL.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-\(prefix)-\(UUID().uuidString).\(fileExtension)")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            return destination
        }

        private func writeTemporaryText(_ text: String, prefix: String, fileExtension: String) throws -> URL {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-\(prefix)-\(UUID().uuidString).\(fileExtension)")
            try text.data(using: .utf8)?.write(to: url, options: .atomic)
            return url
        }

        private func writeTemporaryData(_ data: Data, prefix: String, fileExtension: String) throws -> URL {
            let cleanExtension = safeFileExtension(fileExtension)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-\(prefix)-\(UUID().uuidString).\(cleanExtension)")
            try data.write(to: url, options: .atomic)
            return url
        }

        private func writeTemporaryJSON(_ object: [String: Any], prefix: String) throws -> URL {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhone-\(prefix)-\(UUID().uuidString).json")
            try data.write(to: url, options: .atomic)
            return url
        }

        private func safeFileExtension(_ value: String) -> String {
            let allowed = CharacterSet.alphanumerics
            let scalars = String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return scalars.isEmpty ? "dat" : scalars
        }

        private func preferredFileExtension(mimeType: String, url: URL) -> String {
            if !url.pathExtension.isEmpty {
                return url.pathExtension
            }
            if let type = UTType(mimeType: mimeType),
               let fileExtension = type.preferredFilenameExtension,
               !fileExtension.isEmpty {
                return fileExtension
            }
            return "dat"
        }

        private func httpHeadersPayload(_ response: HTTPURLResponse?) -> [String: String] {
            guard let response else {
                return [:]
            }
            var headers: [String: String] = [:]
            for (key, value) in response.allHeaderFields {
                headers[String(describing: key)] = String(describing: value)
            }
            return headers
        }

        private func uploadCachedSelections(endpoint: String) {
            let token = storedUploadToken()
            let cached = cachedSelectionURLs()
            guard !cached.urls.isEmpty else {
                finishUpload(
                    [
                        "error": "No cached iOS selections are available. Select files or a folder first.",
                        "warnings": cached.warnings.map { $0.dictionary }
                    ]
                )
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    return
                }
                self.upload(
                    selectedURLs: cached.urls,
                    token: token,
                    endpoint: endpoint,
                    mode: "cache-resync",
                    preflightWarnings: cached.warnings,
                    securityScopedURLs: cached.securityScopedURLs
                )
            }
        }

        private func uploadGrantedFilesList(endpoint: String, payload: [String: Any]) {
            let maxEntries = max(1, min(1_000, intValue(payload["max_entries"] ?? payload["limit"] ?? payload["text"]) ?? 200))
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    return
                }
                do {
                    let payload = self.grantedFilesPayload(maxEntries: maxEntries)
                    let fileURL = try self.writeTemporaryJSON(payload, prefix: "granted-files-list")
                    self.upload(
                        selectedURLs: [fileURL],
                        token: self.storedUploadToken(),
                        endpoint: endpoint,
                        mode: "granted-files-list",
                        cleanupURLs: [fileURL]
                    )
                } catch {
                    self.finishUpload(["error": error.localizedDescription])
                }
            }
        }

        private func clearGrantedFileSelections(endpoint: String) {
            let selections = loadCachedSelections()
            for activeURL in activeGrantedSelectionURLs.values {
                activeURL.stopAccessingSecurityScopedResource()
            }
            activeGrantedSelectionURLs.removeAll()
            selections.forEach { removeCachedSelection($0) }
            saveCachedSelections([])
            uploadControlStatus(
                [
                    "control": "granted-files-clear",
                    "cleared_count": selections.count
                ],
                endpoint: endpoint,
                mode: "granted-files-clear"
            )
        }

        private func saveHostFileToGrantedSelection(endpoint: String, payload: [String: Any]) {
            guard !pickerActive else {
                finishUpload(["error": "A picker, share sheet, or host download is already active."])
                return
            }
            pickerActive = true
            downloadHostExport(payload: payload) { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case let .failure(error):
                    self.pickerActive = false
                    self.finishUpload(["error": error.localizedDescription])
                case let .success(download):
                    do {
                        let grant = try self.grantedWritableDirectory(from: payload)
                        defer {
                            if grant.didAccess {
                                grant.directoryURL.stopAccessingSecurityScopedResource()
                            }
                        }
                        let relativePath = try self.grantedSaveRelativePath(from: payload, fallbackFilename: download.filename)
                        var destination = try self.grantedDestinationURL(relativePath: relativePath, under: grant.directoryURL)
                        let parent = destination.deletingLastPathComponent()
                        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

                        let overwrite = self.boolValue(payload["overwrite"]) ?? false
                        var overwritten = false
                        var existingIsDirectory = ObjCBool(false)
                        if FileManager.default.fileExists(atPath: destination.path, isDirectory: &existingIsDirectory) {
                            if existingIsDirectory.boolValue {
                                throw self.codexError("Granted destination is a directory: \(relativePath)")
                            }
                            if overwrite {
                                try FileManager.default.removeItem(at: destination)
                                overwritten = true
                            } else {
                                destination = self.uniqueDestination(in: parent, filename: destination.lastPathComponent)
                            }
                        }

                        try FileManager.default.copyItem(at: download.fileURL, to: destination)
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.uploadControlStatus(
                            [
                                "control": "granted-files-save",
                                "selection_id": grant.selection.id,
                                "selection_name": grant.selection.displayName,
                                "grant_source": grant.source,
                                "filename": destination.lastPathComponent,
                                "relative_path": self.relativePath(for: destination, under: grant.directoryURL, rootName: grant.selection.displayName),
                                "saved_path": destination.path,
                                "source_path": download.sourcePath,
                                "bytes": download.byteCount,
                                "archived": download.archived,
                                "overwrite": overwrite,
                                "overwritten": overwritten
                            ],
                            endpoint: endpoint,
                            mode: "granted-files-save"
                        )
                    } catch {
                        try? FileManager.default.removeItem(at: download.cleanupURL)
                        self.pickerActive = false
                        self.finishUpload(["error": error.localizedDescription])
                    }
                }
            }
        }

        private func createGrantedDirectories(endpoint: String, payload: [String: Any]) {
            do {
                let grant = try grantedWritableDirectory(from: payload)
                defer {
                    if grant.didAccess {
                        grant.directoryURL.stopAccessingSecurityScopedResource()
                    }
                }
                let paths = try grantedRelativePaths(from: payload)
                var created: [[String: Any]] = []
                for path in paths {
                    let directoryURL = try grantedDestinationURL(relativePath: path, under: grant.directoryURL)
                    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                    created.append(grantedMutationRecord(for: directoryURL, root: grant.directoryURL))
                }
                uploadControlStatus(
                    [
                        "control": "granted-files-mkdir",
                        "selection_id": grant.selection.id,
                        "selection_name": grant.selection.displayName,
                        "grant_source": grant.source,
                        "created_count": created.count,
                        "created": created
                    ],
                    endpoint: endpoint,
                    mode: "granted-files-mkdir"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func exportGrantedPaths(endpoint: String, payload: [String: Any]) {
            do {
                let grant = try grantedWritableDirectory(from: payload)
                defer {
                    if grant.didAccess {
                        grant.directoryURL.stopAccessingSecurityScopedResource()
                    }
                }
                let paths = try grantedRelativePaths(from: payload)
                let urls = try paths.map { path in
                    try existingGrantedURL(relativePath: path, under: grant.directoryURL)
                }
                upload(
                    selectedURLs: urls,
                    token: storedUploadToken(),
                    endpoint: endpoint,
                    mode: "granted-files-export",
                    preflightWarnings: [
                        UploadWarning(
                            path: grant.selection.displayName,
                            reason: "Exported \(urls.count) selected path(s) from \(grant.source)."
                        )
                    ]
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func writeTextToGrantedPath(endpoint: String, payload: [String: Any], append: Bool) {
            do {
                let grant = try grantedWritableDirectory(from: payload)
                defer {
                    if grant.didAccess {
                        grant.directoryURL.stopAccessingSecurityScopedResource()
                    }
                }
                let relativePath = try grantedSingleRelativePath(from: payload, keys: ["path", "relative_path", "destination_path", "destination"])
                let destinationURL = try grantedDestinationURL(relativePath: relativePath, under: grant.directoryURL)
                let parent = destinationURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

                var existingIsDirectory = ObjCBool(false)
                let existed = FileManager.default.fileExists(atPath: destinationURL.path, isDirectory: &existingIsDirectory)
                if existingIsDirectory.boolValue {
                    throw codexError("Granted text destination is a directory: \(relativePath)")
                }
                let text = rawStringValue(payload["content"]) ?? rawStringValue(payload["body"]) ?? rawStringValue(payload["text"]) ?? ""
                guard let data = text.data(using: .utf8) else {
                    throw codexError("Granted text payload could not be encoded as UTF-8.")
                }

                if append {
                    if !existed {
                        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
                    }
                    let handle = try FileHandle(forWritingTo: destinationURL)
                    do {
                        try handle.seekToEnd()
                        try handle.write(contentsOf: data)
                        try handle.close()
                    } catch {
                        try? handle.close()
                        throw error
                    }
                } else {
                    try data.write(to: destinationURL, options: .atomic)
                }

                uploadControlStatus(
                    [
                        "control": append ? "granted-files-append-text" : "granted-files-write-text",
                        "selection_id": grant.selection.id,
                        "selection_name": grant.selection.displayName,
                        "grant_source": grant.source,
                        "path": relativePath,
                        "bytes": data.count,
                        "characters": text.count,
                        "created": !existed,
                        "appended": append,
                        "record": grantedMutationRecord(for: destinationURL, root: grant.directoryURL)
                    ],
                    endpoint: endpoint,
                    mode: append ? "granted-files-append-text" : "granted-files-write-text"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func deleteGrantedPaths(endpoint: String, payload: [String: Any]) {
            do {
                let grant = try grantedWritableDirectory(from: payload)
                defer {
                    if grant.didAccess {
                        grant.directoryURL.stopAccessingSecurityScopedResource()
                    }
                }
                let paths = try grantedRelativePaths(from: payload)
                var deleted: [[String: Any]] = []
                for path in paths {
                    let url = try existingGrantedURL(relativePath: path, under: grant.directoryURL)
                    deleted.append(grantedMutationRecord(for: url, root: grant.directoryURL))
                    try FileManager.default.removeItem(at: url)
                }
                uploadControlStatus(
                    [
                        "control": "granted-files-delete",
                        "selection_id": grant.selection.id,
                        "selection_name": grant.selection.displayName,
                        "grant_source": grant.source,
                        "deleted_count": deleted.count,
                        "deleted": deleted
                    ],
                    endpoint: endpoint,
                    mode: "granted-files-delete"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func moveGrantedPath(endpoint: String, payload: [String: Any]) {
            do {
                let grant = try grantedWritableDirectory(from: payload)
                defer {
                    if grant.didAccess {
                        grant.directoryURL.stopAccessingSecurityScopedResource()
                    }
                }
                let fromPath = try grantedSingleRelativePath(from: payload, keys: ["from_path", "source_path", "source", "from", "path"])
                let toPath = try grantedSingleRelativePath(from: payload, keys: ["to_path", "destination_path", "destination", "to"])
                let sourceURL = try existingGrantedURL(relativePath: fromPath, under: grant.directoryURL)
                let destinationURL = try grantedDestinationURL(relativePath: toPath, under: grant.directoryURL)
                let destinationParent = destinationURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: destinationParent, withIntermediateDirectories: true)
                let overwrite = boolValue(payload["overwrite"]) ?? false
                var overwritten: [String: Any] = [:]
                if FileManager.default.fileExists(atPath: destinationURL.path) {
                    if overwrite {
                        overwritten = grantedMutationRecord(for: destinationURL, root: grant.directoryURL)
                        try FileManager.default.removeItem(at: destinationURL)
                    } else {
                        throw codexError("Granted destination already exists: \(toPath)")
                    }
                }
                let before = grantedMutationRecord(for: sourceURL, root: grant.directoryURL)
                try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
                uploadControlStatus(
                    [
                        "control": "granted-files-move",
                        "selection_id": grant.selection.id,
                        "selection_name": grant.selection.displayName,
                        "grant_source": grant.source,
                        "from": before,
                        "to": grantedMutationRecord(for: destinationURL, root: grant.directoryURL),
                        "overwrite": overwrite,
                        "overwritten": overwritten
                    ],
                    endpoint: endpoint,
                    mode: "granted-files-move"
                )
            } catch {
                finishUpload(["error": error.localizedDescription])
            }
        }

        private func grantedFilesPayload(maxEntries: Int) -> [String: Any] {
            let selections = loadCachedSelections()
            var remainingEntries = maxEntries
            var warnings: [UploadWarning] = []
            var records: [[String: Any]] = []
            for selection in selections {
                records.append(
                    grantedSelectionRecord(
                    selection,
                    remainingEntries: &remainingEntries,
                    warnings: &warnings
                    )
                )
            }
            return [
                "control": "granted-files-list",
                "captured_at": ISO8601DateFormatter().string(from: Date()),
                "selection_count": selections.count,
                "max_entries": maxEntries,
                "truncated": remainingEntries <= 0,
                "selections": records,
                "warnings": warnings.map { $0.dictionary }
            ]
        }

        private func grantedSelectionRecord(
            _ selection: CachedSelection,
            remainingEntries: inout Int,
            warnings: inout [UploadWarning]
        ) -> [String: Any] {
            var record: [String: Any] = [
                "id": selection.id,
                "display_name": selection.displayName,
                "mode": selection.mode,
                "cached_at": selection.cachedAt,
                "original_path": selection.originalPath ?? "",
                "has_bookmark": selection.bookmarkData != nil,
                "has_active_grant": activeGrantedSelectionURLs[selection.id] != nil,
                "cached_relative_path": selection.relativePath
            ]

            let cachedURL = cacheDirectoryRoot().appendingPathComponent(selection.relativePath)
            record["cached"] = grantedURLRecord(
                cachedURL,
                label: "cached-copy",
                rootName: selection.displayName,
                remainingEntries: &remainingEntries,
                warnings: &warnings
            )

            if let activeURL = activeGrantedSelectionURLs[selection.id] {
                record["active_grant"] = grantedURLRecord(
                    activeURL,
                    label: "active-picker-grant",
                    rootName: selection.displayName,
                    remainingEntries: &remainingEntries,
                    warnings: &warnings
                )
            }

            if let bookmarkData = selection.bookmarkData {
                var isStale = false
                do {
                    let originalURL = try URL(
                        resolvingBookmarkData: bookmarkData,
                        options: [],
                        relativeTo: nil,
                        bookmarkDataIsStale: &isStale
                    )
                    let didAccess = originalURL.startAccessingSecurityScopedResource()
                    defer {
                        if didAccess {
                            originalURL.stopAccessingSecurityScopedResource()
                        }
                    }
                    var bookmarkRecord = grantedURLRecord(
                        originalURL,
                        label: "security-scoped-bookmark",
                        rootName: selection.displayName,
                        remainingEntries: &remainingEntries,
                        warnings: &warnings
                    )
                    bookmarkRecord["stale"] = isStale
                    bookmarkRecord["security_scoped_access_started"] = didAccess
                    record["bookmark"] = bookmarkRecord
                } catch {
                    record["bookmark"] = [
                        "label": "security-scoped-bookmark",
                        "available": false,
                        "error": error.localizedDescription
                    ]
                }
            }
            return record
        }

        private func grantedURLRecord(
            _ url: URL,
            label: String,
            rootName: String,
            remainingEntries: inout Int,
            warnings: inout [UploadWarning]
        ) -> [String: Any] {
            var isDirectory = ObjCBool(false)
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            var record: [String: Any] = [
                "label": label,
                "available": exists,
                "path": url.path,
                "name": url.lastPathComponent,
                "is_directory": isDirectory.boolValue
            ]
            guard exists else {
                return record
            }

            let keys: Set<URLResourceKey> = [
                .contentModificationDateKey,
                .contentTypeKey,
                .fileSizeKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ]
            let values = try? url.resourceValues(forKeys: keys)
            record["is_file"] = values?.isRegularFile == true
            record["is_symlink"] = values?.isSymbolicLink == true
            record["bytes"] = values?.fileSize ?? 0
            record["type_identifier"] = values?.contentType?.identifier ?? ""
            record["mime_type"] = values?.contentType?.preferredMIMEType ?? ""
            record["modified_at"] = isoString(values?.contentModificationDate)

            if isDirectory.boolValue {
                let inventory = grantedDirectoryEntries(
                    in: url,
                    rootName: rootName,
                    remainingEntries: &remainingEntries
                )
                record["entries"] = inventory.entries
                record["entry_count"] = inventory.entries.count
                record["truncated"] = inventory.truncated
                warnings.append(contentsOf: inventory.warnings)
            }
            return record
        }

        private func grantedWritableDirectory(
            from payload: [String: Any]
        ) throws -> (selection: CachedSelection, directoryURL: URL, didAccess: Bool, source: String) {
            let selection = try grantedSelection(from: payload)
            if let activeURL = activeGrantedSelectionURLs[selection.id] {
                let didAccess = activeURL.startAccessingSecurityScopedResource()
                if isWritableGrantedDirectory(activeURL) {
                    return (selection, activeURL, didAccess, "active-picker-grant")
                }
                if didAccess {
                    activeURL.stopAccessingSecurityScopedResource()
                }
            }

            if let bookmarkData = selection.bookmarkData {
                var isStale = false
                let originalURL = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                let didAccess = originalURL.startAccessingSecurityScopedResource()
                if isWritableGrantedDirectory(originalURL) {
                    return (selection, originalURL, didAccess, isStale ? "stale-security-scoped-bookmark" : "security-scoped-bookmark")
                }
                if didAccess {
                    originalURL.stopAccessingSecurityScopedResource()
                }
            }

            throw codexError("No writable granted iOS folder is available for \(selection.displayName). Select a folder first, then retry granted-files-save.")
        }

        private func grantedSelection(from payload: [String: Any]) throws -> CachedSelection {
            let selections = loadCachedSelections()
            guard !selections.isEmpty else {
                throw codexError("No remembered iOS grants are available. Select a folder first.")
            }
            let requested = (
                stringValue(payload["selection_id"])
                ?? stringValue(payload["grant_id"])
                ?? stringValue(payload["id"])
                ?? stringValue(payload["selection"])
                ?? ""
            ).lowercased()
            if requested.isEmpty {
                return selections.last!
            }
            if let match = selections.first(where: { selection in
                selection.id.lowercased() == requested
                    || selection.displayName.lowercased() == requested
                    || (selection.originalPath ?? "").lowercased() == requested
                    || selection.relativePath.lowercased() == requested
            }) {
                return match
            }
            throw codexError("Requested iOS grant was not found: \(requested)")
        }

        private func isWritableGrantedDirectory(_ url: URL) -> Bool {
            var isDirectory = ObjCBool(false)
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }

        private func grantedSaveRelativePath(from payload: [String: Any], fallbackFilename: String) throws -> String {
            let raw = (
                stringValue(payload["relative_path"])
                ?? stringValue(payload["destination_path"])
                ?? stringValue(payload["destination"])
                ?? stringValue(payload["save_as"])
                ?? fallbackFilename
            )
            let normalized = raw
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains("\u{0}") else {
                throw codexError("Granted save path must be relative.")
            }
            let parts = normalized
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty && $0 != "." }
            guard !parts.isEmpty, !parts.contains("..") else {
                throw codexError("Granted save path cannot contain '..'.")
            }
            return parts.joined(separator: "/")
        }

        private func grantedRelativePaths(from payload: [String: Any]) throws -> [String] {
            let rawValues: [Any]
            if let values = payload["paths"] as? [Any] {
                rawValues = values
            } else if let values = payload["relative_paths"] as? [Any] {
                rawValues = values
            } else {
                rawValues = [
                    payload["path"],
                    payload["relative_path"],
                    payload["text"]
                ].compactMap { $0 }
            }
            var paths: [String] = []
            var seen = Set<String>()
            for rawValue in rawValues {
                let path = try grantedSaveRelativePath(from: ["relative_path": String(describing: rawValue)], fallbackFilename: "")
                guard !seen.contains(path) else {
                    continue
                }
                paths.append(path)
                seen.insert(path)
                if paths.count >= 50 {
                    break
                }
            }
            guard !paths.isEmpty else {
                throw codexError("A relative path inside the granted folder is required.")
            }
            return paths
        }

        private func grantedSingleRelativePath(from payload: [String: Any], keys: [String]) throws -> String {
            for key in keys {
                if let value = stringValue(payload[key]) {
                    return try grantedSaveRelativePath(from: ["relative_path": value], fallbackFilename: "")
                }
            }
            throw codexError("A relative source and destination path are required.")
        }

        private func grantedDestinationURL(relativePath: String, under root: URL) throws -> URL {
            var destination = root
            for part in relativePath.split(separator: "/").map(String.init) {
                destination.appendPathComponent(part)
            }
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            let destinationPath = destination.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
            guard destinationPath == rootPath || destinationPath.hasPrefix(rootPath + "/") else {
                throw codexError("Granted save path escaped the selected folder.")
            }
            return destination
        }

        private func existingGrantedURL(relativePath: String, under root: URL) throws -> URL {
            let url = try grantedDestinationURL(relativePath: relativePath, under: root)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw codexError("Granted path does not exist: \(relativePath)")
            }
            return url
        }

        private func grantedMutationRecord(for url: URL, root: URL) -> [String: Any] {
            let keys: Set<URLResourceKey> = [
                .contentModificationDateKey,
                .contentTypeKey,
                .fileSizeKey,
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ]
            let values = try? url.resourceValues(forKeys: keys)
            let rootPath = root.standardizedFileURL.path
            let filePath = url.standardizedFileURL.path
            let relativePath = filePath.hasPrefix(rootPath + "/")
                ? String(filePath.dropFirst(rootPath.count + 1))
                : url.lastPathComponent
            return [
                "relative_path": relativePath,
                "name": url.lastPathComponent,
                "path": url.path,
                "is_directory": values?.isDirectory == true,
                "is_file": values?.isRegularFile == true,
                "is_symlink": values?.isSymbolicLink == true,
                "bytes": values?.fileSize ?? 0,
                "type_identifier": values?.contentType?.identifier ?? "",
                "mime_type": values?.contentType?.preferredMIMEType ?? "",
                "modified_at": isoString(values?.contentModificationDate)
            ]
        }

        private func grantedDirectoryEntries(
            in directoryURL: URL,
            rootName: String,
            remainingEntries: inout Int
        ) -> (entries: [[String: Any]], truncated: Bool, warnings: [UploadWarning]) {
            let keys: [URLResourceKey] = [
                .contentModificationDateKey,
                .contentTypeKey,
                .fileSizeKey,
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey
            ]
            let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            guard let enumerator = FileManager.default.enumerator(
                at: directoryURL,
                includingPropertiesForKeys: keys,
                options: options
            ) else {
                return ([], false, [])
            }

            var entries: [[String: Any]] = []
            var warnings: [UploadWarning] = []
            for case let fileURL as URL in enumerator {
                guard remainingEntries > 0 else {
                    return (entries, true, warnings)
                }
                do {
                    let values = try fileURL.resourceValues(forKeys: Set(keys))
                    entries.append(
                        [
                            "relative_path": relativePath(for: fileURL, under: directoryURL, rootName: rootName),
                            "name": fileURL.lastPathComponent,
                            "is_directory": values.isDirectory == true,
                            "is_file": values.isRegularFile == true,
                            "is_symlink": values.isSymbolicLink == true,
                            "bytes": values.fileSize ?? 0,
                            "type_identifier": values.contentType?.identifier ?? "",
                            "mime_type": values.contentType?.preferredMIMEType ?? "",
                            "modified_at": isoString(values.contentModificationDate)
                        ]
                    )
                    remainingEntries -= 1
                } catch {
                    warnings.append(UploadWarning(path: fileURL.lastPathComponent, reason: error.localizedDescription))
                }
            }
            return (entries, false, warnings)
        }

        private func upload(
            selectedURLs urls: [URL],
            token: String,
            endpoint: String,
            mode: String,
            preflightWarnings: [UploadWarning] = [],
            cleanupURLs: [URL] = [],
            securityScopedURLs: [URL] = []
        ) {
            guard let uploadURL = uploadURL(for: endpoint) else {
                securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
                finishUpload(["error": "Upload endpoint is invalid."])
                return
            }

            let boundary = "CodexIPhoneBoundary-\(UUID().uuidString)"
            let bodyURL: URL
            let fileCount: Int
            let warnings: [UploadWarning]
            do {
                let body = try makeMultipartBody(from: urls, boundary: boundary, mode: mode)
                bodyURL = body.url
                fileCount = body.fileCount
                warnings = preflightWarnings + body.warnings
            } catch {
                securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
                finishUpload(["error": error.localizedDescription])
                return
            }
            securityScopedURLs.forEach { $0.stopAccessingSecurityScopedResource() }

            guard fileCount > 0 else {
                try? FileManager.default.removeItem(at: bodyURL)
                finishUpload(
                    [
                        "error": "No readable files were selected.",
                        "warnings": warnings.map { $0.dictionary }
                    ]
                )
                return
            }

            var request = URLRequest(url: uploadURL)
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            URLSession.shared.uploadTask(with: request, fromFile: bodyURL) { [weak self] data, response, error in
                try? FileManager.default.removeItem(at: bodyURL)
                cleanupURLs.forEach { try? FileManager.default.removeItem(at: $0) }
                if let error {
                    self?.finishUpload(["error": error.localizedDescription])
                    return
                }
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard let data, !data.isEmpty else {
                    self?.finishUpload(["error": "Upload returned no response.", "status": statusCode])
                    return
                }
                let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                var payload = object ?? ["error": "Upload response was not JSON."]
                if !warnings.isEmpty {
                    payload["warnings"] = warnings.map { $0.dictionary }
                }
                if !(200..<300).contains(statusCode) {
                    payload["error"] = payload["error"] ?? "Upload failed."
                    payload["status"] = statusCode
                }
                self?.finishUpload(payload)
            }.resume()
        }

        private func cacheSelectedItems(_ urls: [URL], mode: String) -> [UploadWarning] {
            guard !urls.isEmpty else {
                return []
            }
            var warnings: [UploadWarning] = []
            var selections = loadCachedSelections()
            for url in urls {
                let id = UUID().uuidString
                let cacheRoot = cacheDirectoryRoot().appendingPathComponent(id, isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
                    let didAccess = url.startAccessingSecurityScopedResource()
                    var keepActiveAccess = false
                    defer {
                        if didAccess && !keepActiveAccess {
                            url.stopAccessingSecurityScopedResource()
                        }
                    }
                    let cachedURL = try cacheSelectedURL(url, into: cacheRoot)
                    selections.append(
                        CachedSelection(
                            id: id,
                            displayName: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent,
                            mode: mode,
                            relativePath: cacheRoot.lastPathComponent + "/" + cachedURL.lastPathComponent,
                            originalPath: url.path,
                            bookmarkData: bookmarkData(for: url),
                            cachedAt: ISO8601DateFormatter().string(from: Date())
                        )
                    )
                    if didAccess {
                        activeGrantedSelectionURLs[id] = url
                        keepActiveAccess = true
                    }
                } catch {
                    try? FileManager.default.removeItem(at: cacheRoot)
                    warnings.append(uploadWarning(for: url, reason: "Could not cache selection: \(error.localizedDescription)"))
                }
            }
            if selections.count > Self.maxCachedSelectionCount {
                let removed = selections.prefix(selections.count - Self.maxCachedSelectionCount)
                removed.forEach { removeCachedSelection($0) }
                selections = Array(selections.suffix(Self.maxCachedSelectionCount))
            }
            saveCachedSelections(selections)
            return warnings
        }

        private func cachedSelectionURLs() -> (urls: [URL], warnings: [UploadWarning], securityScopedURLs: [URL]) {
            var urls: [URL] = []
            var warnings: [UploadWarning] = []
            var securityScopedURLs: [URL] = []
            var existingSelections: [CachedSelection] = []
            for selection in loadCachedSelections() {
                var usedOriginalBookmark = false
                if let activeURL = activeGrantedSelectionURLs[selection.id] {
                    if FileManager.default.fileExists(atPath: activeURL.path) {
                        urls.append(activeURL)
                        existingSelections.append(selection)
                        continue
                    } else {
                        activeURL.stopAccessingSecurityScopedResource()
                        activeGrantedSelectionURLs.removeValue(forKey: selection.id)
                        warnings.append(UploadWarning(path: selection.displayName, reason: "Active iOS picker grant is no longer available; using copied cache if present."))
                    }
                }
                if let bookmarkData = selection.bookmarkData {
                    var isStale = false
                    do {
                        let originalURL = try URL(
                            resolvingBookmarkData: bookmarkData,
                            options: [],
                            relativeTo: nil,
                            bookmarkDataIsStale: &isStale
                        )
                        let didAccess = originalURL.startAccessingSecurityScopedResource()
                        if FileManager.default.fileExists(atPath: originalURL.path) {
                            urls.append(originalURL)
                            if didAccess {
                                securityScopedURLs.append(originalURL)
                            }
                            existingSelections.append(selection)
                            usedOriginalBookmark = true
                            if isStale {
                                warnings.append(UploadWarning(path: selection.displayName, reason: "Original iOS bookmark is stale; resync used it once and kept the copied cache fallback."))
                            }
                        } else {
                            if didAccess {
                                originalURL.stopAccessingSecurityScopedResource()
                            }
                            warnings.append(UploadWarning(path: selection.displayName, reason: "Original iOS selection is no longer available; using copied cache if present."))
                        }
                    } catch {
                        warnings.append(UploadWarning(path: selection.displayName, reason: "Could not reopen original iOS selection: \(error.localizedDescription). Using copied cache if present."))
                    }
                }
                if usedOriginalBookmark {
                    continue
                }

                let cachedURL = cacheDirectoryRoot().appendingPathComponent(selection.relativePath)
                if FileManager.default.fileExists(atPath: cachedURL.path) {
                    urls.append(cachedURL)
                    existingSelections.append(selection)
                } else {
                    warnings.append(UploadWarning(path: selection.displayName, reason: "Cached selection is no longer available."))
                }
            }
            if existingSelections.count != loadCachedSelections().count {
                saveCachedSelections(existingSelections)
            }
            return (urls, warnings, securityScopedURLs)
        }

        private func bookmarkData(for url: URL) -> Data? {
            do {
                return try url.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            } catch {
                return nil
            }
        }

        private func cacheSelectedURL(_ url: URL, into cacheRoot: URL) throws -> URL {
            var isDirectory = ObjCBool(false)
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            let destination = cacheRoot.appendingPathComponent(safeCacheName(url.lastPathComponent), isDirectory: isDirectory.boolValue)
            if isDirectory.boolValue {
                try cacheDirectory(url, to: destination)
            } else {
                try cacheFile(url, to: destination)
            }
            return destination
        }

        private func cacheDirectory(_ sourceURL: URL, to destinationURL: URL) throws {
            let files = try coordinatedDirectoryFiles(in: sourceURL)
            for file in files {
                let safeRelative = safeCacheRelativePath(file.relativePath)
                let fileDestination = destinationURL.deletingLastPathComponent().appendingPathComponent(safeRelative)
                try cacheFile(file.url, to: fileDestination)
            }
        }

        private func cacheFile(_ sourceURL: URL, to destinationURL: URL) throws {
            try FileManager.default.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: destinationURL)
            do {
                try appendCoordinatedFileContents(fileURL: sourceURL, bodyHandle: handle)
                handle.closeFile()
            } catch {
                handle.closeFile()
                try? FileManager.default.removeItem(at: destinationURL)
                throw error
            }
        }

        private func loadCachedSelections() -> [CachedSelection] {
            guard let data = UserDefaults.standard.data(forKey: Self.cacheDefaultsKey),
                  let selections = try? JSONDecoder().decode([CachedSelection].self, from: data) else {
                return []
            }
            return selections
        }

        private func saveCachedSelections(_ selections: [CachedSelection]) {
            guard let data = try? JSONEncoder().encode(selections) else {
                return
            }
            UserDefaults.standard.set(data, forKey: Self.cacheDefaultsKey)
        }

        private func cacheDirectoryRoot() -> URL {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let root = base.appendingPathComponent(Self.cacheDirectoryName, isDirectory: true)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return root
        }

        private func removeCachedSelection(_ selection: CachedSelection) {
            let firstPathComponent = selection.relativePath.split(separator: "/").first.map(String.init) ?? selection.id
            let selectionRoot = cacheDirectoryRoot().appendingPathComponent(firstPathComponent, isDirectory: true)
            try? FileManager.default.removeItem(at: selectionRoot)
        }

        private func safeCacheRelativePath(_ value: String) -> String {
            let parts = value.split(separator: "/").map { safeCacheName(String($0)) }.filter { !$0.isEmpty }
            return parts.isEmpty ? "selection" : parts.joined(separator: "/")
        }

        private func safeCacheName(_ value: String) -> String {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._- "))
            let scalars = String(value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if scalars.isEmpty || scalars == "." || scalars == ".." {
                return "selection"
            }
            return scalars
        }

        private func stringValue(_ value: Any?) -> String? {
            guard let value else {
                return nil
            }
            let text: String
            if let string = value as? String {
                text = string
            } else {
                text = String(describing: value)
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        private func rawStringValue(_ value: Any?) -> String? {
            guard let value else {
                return nil
            }
            if let string = value as? String {
                return string
            }
            return String(describing: value)
        }

        private func webViewJavaScriptJSONValue(_ value: Any?, depth: Int = 0) -> Any {
            guard let value else {
                return NSNull()
            }
            if depth > 6 {
                return String(describing: value).prefix(4096).description
            }
            if let string = value as? String {
                return String(string.prefix(100_000))
            }
            if let bool = value as? Bool {
                return bool
            }
            if let number = value as? NSNumber {
                return number
            }
            if value is NSNull {
                return NSNull()
            }
            if let array = value as? [Any] {
                return array.prefix(200).map { webViewJavaScriptJSONValue($0, depth: depth + 1) }
            }
            if let dictionary = value as? [String: Any] {
                var result: [String: Any] = [:]
                for (key, child) in dictionary.prefix(200) {
                    result[String(key.prefix(200))] = webViewJavaScriptJSONValue(child, depth: depth + 1)
                }
                return result
            }
            if let dictionary = value as? [AnyHashable: Any] {
                var result: [String: Any] = [:]
                for (key, child) in dictionary.prefix(200) {
                    result[String(describing: key).prefix(200).description] = webViewJavaScriptJSONValue(child, depth: depth + 1)
                }
                return result
            }
            return String(describing: value).prefix(100_000).description
        }

        private func stringListValue(_ value: Any?) -> [String] {
            guard let value else {
                return []
            }
            let rawValues: [Any]
            if let values = value as? [Any] {
                rawValues = values
            } else {
                rawValues = String(describing: value).components(separatedBy: CharacterSet(charactersIn: ",\n"))
            }
            var result: [String] = []
            var seen = Set<String>()
            for raw in rawValues {
                let text = String(describing: raw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !seen.contains(text) else {
                    continue
                }
                result.append(text)
                seen.insert(text)
            }
            return result
        }

        private func intValue(_ value: Any?) -> Int? {
            guard let value else {
                return nil
            }
            if let int = value as? Int {
                return int
            }
            if let number = value as? NSNumber {
                return number.intValue
            }
            return Int(String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines))
        }

        private func doubleValue(_ value: Any?) -> Double? {
            guard let value else {
                return nil
            }
            if let double = value as? Double {
                return double
            }
            if let number = value as? NSNumber {
                return number.doubleValue
            }
            return Double(String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines))
        }

        private func uint64Value(_ value: Any?) -> UInt64? {
            guard let value else {
                return nil
            }
            if let uint = value as? UInt64 {
                return uint
            }
            if let number = value as? NSNumber {
                return number.uint64Value
            }
            return UInt64(String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines))
        }

        private func boolValue(_ value: Any?) -> Bool? {
            guard let value else {
                return nil
            }
            if let bool = value as? Bool {
                return bool
            }
            if let number = value as? NSNumber {
                return number.boolValue
            }
            switch String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1", "on":
                return true
            case "false", "no", "0", "off":
                return false
            default:
                return nil
            }
        }

        private func codexError(_ message: String) -> NSError {
            NSError(
                domain: "CodexIPhone",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }

        private func hostDocumentsRoot() throws -> URL {
            guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
                throw codexError("Documents directory is not available.")
            }
            let root = documents.appendingPathComponent("CodexHostFiles", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return root
        }

        private func hostClipboardRoot() throws -> URL {
            let root = try hostDocumentsRoot().appendingPathComponent("ClipboardFiles", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return root
        }

        private func appDocumentPathStrings(from payload: [String: Any], allowRoot: Bool) throws -> [String] {
            var values = stringListValue(payload["paths"])
            if values.isEmpty {
                values = stringListValue(payload["path"])
            }
            if values.isEmpty {
                values = stringListValue(payload["relative_paths"])
            }
            if values.isEmpty {
                values = stringListValue(payload["relative_path"])
            }
            if values.isEmpty {
                values = stringListValue(payload["text"])
            }

            var paths: [String] = []
            var seen = Set<String>()
            for value in values {
                let normalized = try normalizedAppDocumentPath(value, allowRoot: allowRoot)
                guard !seen.contains(normalized) else {
                    continue
                }
                paths.append(normalized)
                seen.insert(normalized)
                if paths.count >= 50 {
                    break
                }
            }
            guard !paths.isEmpty else {
                throw codexError("A relative path inside CodexHostFiles is required.")
            }
            return paths
        }

        private func normalizedAppDocumentPath(_ value: String, allowRoot: Bool) throws -> String {
            let raw = value
                .replacingOccurrences(of: "\\", with: "/")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else {
                throw codexError("App document path is empty.")
            }
            if raw == "." || raw == "./" {
                if allowRoot {
                    return "."
                }
                throw codexError("Deleting the CodexHostFiles root is not allowed.")
            }
            if raw.hasPrefix("/") || raw.contains("\u{0}") {
                throw codexError("App document paths must be relative to CodexHostFiles.")
            }
            let parts = raw
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty && $0 != "." }
            if parts.isEmpty {
                if allowRoot {
                    return "."
                }
                throw codexError("Deleting the CodexHostFiles root is not allowed.")
            }
            if parts.contains("..") {
                throw codexError("App document paths cannot contain '..'.")
            }
            return parts.joined(separator: "/")
        }

        private func resolveAppDocumentURL(_ relativePath: String, allowRoot: Bool) throws -> URL {
            let root = try hostDocumentsRoot()
            let normalized = try normalizedAppDocumentPath(relativePath, allowRoot: allowRoot)
            if normalized == "." {
                return root
            }
            var candidate = root
            for part in normalized.split(separator: "/").map(String.init) {
                candidate.appendPathComponent(part)
            }
            guard FileManager.default.fileExists(atPath: candidate.path) else {
                throw codexError("App document path does not exist: \(normalized)")
            }
            guard isURLInsideAppDocuments(candidate, root: root) else {
                throw codexError("Resolved app document path escaped CodexHostFiles.")
            }
            return candidate.standardizedFileURL.resolvingSymlinksInPath()
        }

        private func isURLInsideAppDocuments(_ url: URL, root: URL) -> Bool {
            let rootURL = root.standardizedFileURL.resolvingSymlinksInPath()
            let candidateURL = url.standardizedFileURL.resolvingSymlinksInPath()
            return candidateURL.path == rootURL.path || candidateURL.path.hasPrefix(rootURL.path + "/")
        }

        private func appDocumentRecords(in root: URL, limit: Int) throws -> [[String: Any]] {
            let keys: [URLResourceKey] = [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey
            ]
            let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: options
            ) else {
                return []
            }

            var records: [[String: Any]] = []
            for case let fileURL as URL in enumerator {
                guard isURLInsideAppDocuments(fileURL, root: root) else {
                    continue
                }
                records.append(appDocumentRecord(for: fileURL, root: root))
                if records.count >= limit {
                    break
                }
            }
            return records
        }

        private func appDocumentRecord(for url: URL, root: URL) -> [String: Any] {
            let keys: Set<URLResourceKey> = [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey
            ]
            let values = try? url.resourceValues(forKeys: keys)
            var record: [String: Any] = [
                "relative_path": appDocumentRelativePath(for: url, root: root),
                "name": url.lastPathComponent,
                "path": url.path,
                "is_directory": values?.isDirectory == true,
                "is_file": values?.isRegularFile == true,
                "is_symlink": values?.isSymbolicLink == true,
                "bytes": values?.fileSize ?? 0
            ]
            if let modified = values?.contentModificationDate {
                record["modified_at"] = isoString(modified)
            }
            return record
        }

        private func appDocumentRelativePath(for url: URL, root: URL) -> String {
            let rootPath = root.standardizedFileURL.path
            let filePath = url.standardizedFileURL.path
            if filePath == rootPath {
                return "."
            }
            if filePath.hasPrefix(rootPath + "/") {
                return String(filePath.dropFirst(rootPath.count + 1))
            }
            return url.lastPathComponent
        }

        private func uniqueDestination(in directory: URL, filename: String) -> URL {
            let safeName = safeCacheName(filename)
            var destination = directory.appendingPathComponent(safeName)
            let fileExtension = destination.pathExtension
            let baseName = destination.deletingPathExtension().lastPathComponent
            var counter = 2
            while FileManager.default.fileExists(atPath: destination.path) {
                let candidateName = fileExtension.isEmpty
                    ? "\(baseName)-\(counter)"
                    : "\(baseName)-\(counter).\(fileExtension)"
                destination = directory.appendingPathComponent(candidateName)
                counter += 1
            }
            return destination
        }

        private func photosMediaKind(for fileURL: URL) -> String? {
            let resourceType = try? fileURL.resourceValues(forKeys: [.contentTypeKey]).contentType
            let extensionType = UTType(filenameExtension: fileURL.pathExtension)
            let type = resourceType ?? extensionType
            if type?.conforms(to: .image) == true {
                return "image"
            }
            if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true {
                return "video"
            }
            return nil
        }

        private func makeMultipartBody(
            from urls: [URL],
            boundary: String,
            mode: String
        ) throws -> (url: URL, fileCount: Int, warnings: [UploadWarning]) {
            let bodyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhoneUpload-\(UUID().uuidString).multipart")
            FileManager.default.createFile(atPath: bodyURL.path, contents: nil)
            let bodyHandle = try FileHandle(forWritingTo: bodyURL)
            var fileCount = 0
            var warnings: [UploadWarning] = []
            appendFormField(
                name: "source",
                value: "native-wkwebview-\(mode)",
                boundary: boundary,
                bodyHandle: bodyHandle
            )
            for url in urls {
                let result = appendSelectedURL(url, boundary: boundary, bodyHandle: bodyHandle)
                fileCount += result.fileCount
                warnings.append(contentsOf: result.warnings)
            }
            write("--\(boundary)--\r\n", to: bodyHandle)
            bodyHandle.closeFile()
            return (bodyURL, fileCount, warnings)
        }

        private func appendSelectedURL(
            _ url: URL,
            boundary: String,
            bodyHandle: FileHandle
        ) -> (fileCount: Int, warnings: [UploadWarning]) {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            var isDirectory = ObjCBool(false)
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if isDirectory.boolValue {
                return appendDirectory(url, boundary: boundary, bodyHandle: bodyHandle)
            }

            do {
                try appendFileField(
                    fileURL: url,
                    relativePath: url.lastPathComponent,
                    boundary: boundary,
                    bodyHandle: bodyHandle
                )
                return (1, [])
            } catch {
                return (0, [uploadWarning(for: url, reason: error.localizedDescription)])
            }
        }

        private func appendDirectory(
            _ directoryURL: URL,
            boundary: String,
            bodyHandle: FileHandle
        ) -> (fileCount: Int, warnings: [UploadWarning]) {
            var fileCount = 0
            var warnings: [UploadWarning] = []
            let files: [DirectoryFile]
            do {
                files = try coordinatedDirectoryFiles(in: directoryURL)
            } catch {
                return (0, [uploadWarning(for: directoryURL, reason: error.localizedDescription)])
            }
            for file in files {
                do {
                    try appendFileField(
                        fileURL: file.url,
                        relativePath: file.relativePath,
                        boundary: boundary,
                        bodyHandle: bodyHandle
                    )
                    fileCount += 1
                } catch {
                    warnings.append(UploadWarning(path: file.relativePath, reason: error.localizedDescription))
                }
            }
            return (fileCount, warnings)
        }

        private func coordinatedDirectoryFiles(in directoryURL: URL) throws -> [DirectoryFile] {
            var files: [DirectoryFile] = []
            var callbackError: Error?
            var coordinationError: NSError?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(readingItemAt: directoryURL, options: [], error: &coordinationError) { coordinatedDirectory in
                do {
                    files = try directoryFiles(in: coordinatedDirectory, rootName: directoryURL.lastPathComponent)
                } catch {
                    callbackError = error
                }
            }
            if let coordinationError {
                throw coordinationError
            }
            if let callbackError {
                throw callbackError
            }
            return files
        }

        private func directoryFiles(in directoryURL: URL, rootName: String) throws -> [DirectoryFile] {
            let keys: [URLResourceKey] = [.isRegularFileKey, .contentTypeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
            let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            guard let enumerator = FileManager.default.enumerator(
                at: directoryURL,
                includingPropertiesForKeys: keys,
                options: options
            ) else {
                return []
            }

            var files: [DirectoryFile] = []
            for case let fileURL as URL in enumerator {
                let values = try fileURL.resourceValues(forKeys: Set(keys))
                guard values.isRegularFile == true else {
                    continue
                }
                files.append(
                    DirectoryFile(
                        url: fileURL,
                        relativePath: relativePath(for: fileURL, under: directoryURL, rootName: rootName)
                    )
                )
            }
            return files
        }

        private func relativePath(for fileURL: URL, under directoryURL: URL, rootName: String? = nil) -> String {
            let basePath = directoryURL.standardizedFileURL.path
            let filePath = fileURL.standardizedFileURL.path
            let suffix: String
            if filePath.hasPrefix(basePath + "/") {
                suffix = String(filePath.dropFirst(basePath.count + 1))
            } else {
                suffix = fileURL.lastPathComponent
            }
            return "\((rootName ?? directoryURL.lastPathComponent))/\(suffix)"
        }

        private func uploadWarning(for url: URL, reason: String) -> UploadWarning {
            UploadWarning(path: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent, reason: reason)
        }

        private func mimeType(for fileURL: URL) -> String {
            let values = try? fileURL.resourceValues(forKeys: [.contentTypeKey])
            return values?.contentType?.preferredMIMEType ?? "application/octet-stream"
        }

        private func uploadURL(for endpoint: String) -> URL? {
            if let absolute = URL(string: endpoint), absolute.scheme != nil {
                return absolute
            }
            let baseURL = requestedURL ?? webView?.url
            return URL(string: endpoint, relativeTo: baseURL)?.absoluteURL
        }

        private func appendFormField(
            name: String,
            value: String,
            boundary: String,
            bodyHandle: FileHandle
        ) {
            write("--\(boundary)\r\n", to: bodyHandle)
            write("Content-Disposition: form-data; name=\"\(multipartQuoted(name))\"\r\n\r\n", to: bodyHandle)
            write("\(value)\r\n", to: bodyHandle)
        }

        private func appendFileField(
            fileURL: URL,
            relativePath: String,
            boundary: String,
            bodyHandle: FileHandle
        ) throws {
            let sectionURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("CodexIPhoneUploadSection-\(UUID().uuidString).multipart")
            FileManager.default.createFile(atPath: sectionURL.path, contents: nil)
            let sectionHandle = try FileHandle(forWritingTo: sectionURL)
            do {
                try appendFileFieldSection(
                    fileURL: fileURL,
                    relativePath: relativePath,
                    boundary: boundary,
                    bodyHandle: sectionHandle
                )
                sectionHandle.closeFile()
                try streamFileContents(from: sectionURL, to: bodyHandle)
                try? FileManager.default.removeItem(at: sectionURL)
            } catch {
                sectionHandle.closeFile()
                try? FileManager.default.removeItem(at: sectionURL)
                throw error
            }
        }

        private func appendFileFieldSection(
            fileURL: URL,
            relativePath: String,
            boundary: String,
            bodyHandle: FileHandle
        ) throws {
            appendFormField(
                name: "relative_paths",
                value: relativePath,
                boundary: boundary,
                bodyHandle: bodyHandle
            )
            appendFormField(
                name: "client_modified",
                value: clientModified(for: fileURL),
                boundary: boundary,
                bodyHandle: bodyHandle
            )
            write("--\(boundary)\r\n", to: bodyHandle)
            write(
                "Content-Disposition: form-data; name=\"files\"; filename=\"\(multipartQuoted(fileURL.lastPathComponent))\"\r\n",
                to: bodyHandle
            )
            write("Content-Type: \(mimeType(for: fileURL))\r\n\r\n", to: bodyHandle)

            try appendCoordinatedFileContents(fileURL: fileURL, bodyHandle: bodyHandle)
            write("\r\n", to: bodyHandle)
        }

        private func appendCoordinatedFileContents(fileURL: URL, bodyHandle: FileHandle) throws {
            try prepareExternalFileForReading(fileURL)
            var callbackError: Error?
            var coordinationError: NSError?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordinationError) { coordinatedURL in
                do {
                    try streamFileContents(from: coordinatedURL, to: bodyHandle)
                } catch {
                    callbackError = error
                }
            }
            if let coordinationError {
                throw coordinationError
            }
            if let callbackError {
                throw callbackError
            }
        }

        private func streamFileContents(from fileURL: URL, to bodyHandle: FileHandle) throws {
            let input = try FileHandle(forReadingFrom: fileURL)
            defer {
                input.closeFile()
            }
            while true {
                let chunk = input.readData(ofLength: 1024 * 1024)
                if chunk.isEmpty {
                    break
                }
                bodyHandle.write(chunk)
            }
        }

        private func prepareExternalFileForReading(_ fileURL: URL) throws {
            let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isUbiquitousItem == true,
                  !isReadableUbiquitousStatus(values.ubiquitousItemDownloadingStatus) else {
                return
            }
            try FileManager.default.startDownloadingUbiquitousItem(at: fileURL)

            let deadline = Date().addingTimeInterval(Self.externalFileDownloadTimeout)
            while Date() < deadline {
                let latest = try? fileURL.resourceValues(forKeys: keys)
                if isReadableUbiquitousStatus(latest?.ubiquitousItemDownloadingStatus) {
                    return
                }
                Thread.sleep(forTimeInterval: Self.externalFileDownloadPollInterval)
            }

            let status = (try? fileURL.resourceValues(forKeys: keys).ubiquitousItemDownloadingStatus?.rawValue) ?? "unknown"
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: CocoaError.Code.fileReadUnknown.rawValue,
                userInfo: [
                    NSFilePathErrorKey: fileURL.path,
                    NSLocalizedDescriptionKey: "iCloud file is still downloading (\(status)): \(fileURL.lastPathComponent)"
                ]
            )
        }

        private func isReadableUbiquitousStatus(_ status: URLUbiquitousItemDownloadingStatus?) -> Bool {
            status == .current || status == .downloaded
        }

        private func write(_ string: String, to bodyHandle: FileHandle) {
            bodyHandle.write(Data(string.utf8))
        }

        private func multipartQuoted(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
        }

        private func clientModified(for fileURL: URL) -> String {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
            guard let date = values?.contentModificationDate else {
                return ""
            }
            return ISO8601DateFormatter().string(from: date)
        }

        private func finishUpload(_ payload: [String: Any]) {
            guard JSONSerialization.isValidJSONObject(payload),
                  let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                finishUpload(["error": "Upload callback could not encode the response."])
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.webView?.evaluateJavaScript(
                    "window.CodexIPhoneNativeUploadComplete && window.CodexIPhoneNativeUploadComplete(\(json));"
                )
            }
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
        ) {
            if #available(iOS 14.0, *) {
                completionHandler([.banner, .list, .sound])
            } else {
                completionHandler([.alert, .sound])
            }
        }

        private func topViewController(from root: UIViewController?) -> UIViewController? {
            if let navigation = root as? UINavigationController {
                return topViewController(from: navigation.visibleViewController)
            }
            if let tab = root as? UITabBarController {
                return topViewController(from: tab.selectedViewController)
            }
            if let presented = root?.presentedViewController {
                return topViewController(from: presented)
            }
            return root
        }
    }
}

private extension Data {
    mutating func append(_ string: String) {
        append(Data(string.utf8))
    }
}

private extension Error {
    var isWebKitCancellation: Bool {
        let nsError = self as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }
}
