import AVFoundation
import CoreGraphics
import Foundation
import FreedomCore
import ImageIO
import Testing
@testable import FreedomPassword

@MainActor
@Suite("Mídias")
struct MediaTests {
    static let password = "senha mestra de teste longa"

    private func unlocked(mediaOpen: Bool = true) async throws -> (VaultSession, SecretKey) {
        let session = makeSession()
        await session.load()
        let key = try await session.createVault(password: Self.password)
        session.finishSetup()
        if mediaOpen { try await session.openMedia(password: Self.password) }
        return (session, key)
    }

    private func album(_ title: String = "Viagem", sensitive: Bool = false) -> VaultItem {
        VaultItem(content: .mediaAlbum(MediaAlbum(title: title)), requiresConfirmation: sensitive)
    }

    private static func photo(width: Int = 1600, height: Int = 900, taken: String? = nil) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        let exif = taken.map { [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: $0]] as CFDictionary }
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), exif)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @discardableResult
    private func add(_ data: Data, to album: VaultItem, in session: VaultSession) async throws -> AttachmentRef {
        try await session.addAttachment(to: album.id, fileName: "foto.jpg", contentType: "public.jpeg", data: data,
                                        preview: MediaImage.preview(of: data))
    }

    @Test func previewIsSmallAndReadsTheCaptureDate() throws {
        let preview = try #require(MediaImage.preview(of: Self.photo(taken: "2025:03:14 10:20:30")))
        let image = try #require(MediaImage.decode(preview.jpeg, maximumSide: 4096))
        #expect(max(image.width, image.height) == MediaImage.previewSide)
        let date = try #require(preview.capturedAt)
        #expect(Calendar.current.dateComponents([.year, .month, .day], from: date) == DateComponents(year: 2025, month: 3, day: 14))
        #expect(MediaImage.preview(of: Data("não é imagem".utf8)) == nil)
    }

    @Test func previewIsStoredEncryptedSyncedAndDeletedWithThePhoto() async throws {
        let (session, _) = try await unlocked()
        let album = album()
        try session.save(album)
        var changes: [VaultSession.LocalChange] = []
        session.onLocalChange = { changes.append($0) }
        let data = try Self.photo()
        let ref = try await add(data, to: album, in: session)
        let thumbnail = try #require(ref.thumbnailID)
        let stored = try #require(session.storage.readAttachment(thumbnail))
        #expect(stored.range(of: try #require(MediaImage.preview(of: data)).jpeg) == nil)
        #expect(changes.contains(.attachment(ref.id)) && changes.contains(.attachment(thumbnail)))
        session.removeOrphanAttachments()
        #expect(session.storage.hasAttachment(thumbnail)) // a preview is not an orphan

        try session.trashAttachment(ref.id, from: album.id)
        session.removeOrphanAttachments()
        #expect(session.storage.hasAttachment(ref.id) && session.storage.hasAttachment(thumbnail))
        try session.deleteForGood(session.mediaTrash)
        #expect(!session.storage.hasAttachment(ref.id) && !session.storage.hasAttachment(thumbnail))
        #expect(changes.contains(.attachmentDeletion(thumbnail)))
    }

    @Test func gridFetchesOnlyThePreviewAndLockingForgetsIt() async throws {
        let (session, _) = try await unlocked()
        let album = album()
        try session.save(album)
        let ref = try await add(Self.photo(), to: album, in: session)
        let files = Dictionary(uniqueKeysWithValues: try ref.fileIDs.map { ($0, try #require(session.storage.readAttachment($0))) })
        ref.fileIDs.forEach(session.storage.deleteAttachment)
        var fetched: [UUID] = []
        session.attachmentFetcher = { id in fetched.append(id); return files[id] }
        #expect(await session.thumbnail(for: ref) != nil)
        #expect(fetched == [ref.thumbnailID])
        #expect(!session.storage.hasAttachment(ref.id))
        session.lock()
        #expect(await session.thumbnail(for: ref) == nil)
    }

    @Test func photosNeedTheMasterPasswordEvenWithTheVaultOpen() async throws {
        let (session, _) = try await unlocked(mediaOpen: false)
        let album = album()
        let login = VaultItem.login("Banco")
        try session.save(album)
        try session.save(login)
        let data = try Self.photo()
        let photo = try await add(data, to: album, in: session)
        let file = try await session.addAttachment(to: login.id, fileName: "a.txt", contentType: "public.plain-text", data: Data("a".utf8))

        #expect(session.isUnlocked && !session.mediaIsOpen)
        #expect(await session.thumbnail(for: photo) == nil)
        await #expect(throws: VaultSession.SessionError.mediaClosed) { try await session.attachmentData(photo) }
        #expect(try await session.attachmentData(file) == Data("a".utf8)) // other items' files open as before

        await #expect(throws: VaultSession.SessionError.wrongPassword) { try await session.openMedia(password: "outra senha") }
        #expect(!session.mediaIsOpen)
        try await session.openMedia(password: Self.password)
        #expect(try await session.attachmentData(photo) == data)
        #expect(await session.thumbnail(for: photo) != nil)

        session.closeMedia()
        #expect(await session.thumbnail(for: photo) == nil) // not even from the memory cache
    }

    @Test func mediaClosesWhenIdleAndOnLock() async throws {
        let (session, _) = try await unlocked()
        session.closeMediaIfIdle(now: .now.addingTimeInterval(VaultSession.mediaIdleLimit - 30))
        #expect(session.mediaIsOpen)
        session.closeMediaIfIdle(now: .now.addingTimeInterval(VaultSession.mediaIdleLimit + 1))
        #expect(!session.mediaIsOpen && session.isUnlocked)

        try await session.openMedia(password: Self.password)
        session.lock()
        try await session.unlock(password: Self.password)
        #expect(session.isUnlocked && !session.mediaIsOpen)
    }

    @Test func backupFirstBringsWhatIsOnlyInICloud() async throws {
        let (session, _) = try await unlocked()
        let album = album()
        try session.save(album)
        let here = try await add(Self.photo(), to: album, in: session)
        let away = try await add(Self.photo(), to: album, in: session)
        let lost = try await session.addAttachment(to: album.id, fileName: "perdida.jpg", contentType: "public.jpeg", data: Data("x".utf8))
        let files = Dictionary(uniqueKeysWithValues: try away.fileIDs.map { ($0, try #require(session.storage.readAttachment($0))) })
        (away.fileIDs + lost.fileIDs).forEach(session.storage.deleteAttachment)
        session.attachmentFetcher = { files[$0] }
        #expect(await session.downloadMissingAttachments() == ["perdida.jpg"])
        #expect(Set(session.attachmentFilesForBackup().map(\.id)) == Set(here.fileIDs + away.fileIDs))
    }

    @Test func albumFromAnotherVaultComesBackWithPhotosAndPreviews() async throws {
        let (other, key) = try await unlocked()
        let album = album()
        try other.save(album)
        let data = try Self.photo()
        try await add(data, to: album, in: other)
        let url = FileManager.default.temporaryDirectory.appending(path: "album-\(UUID().uuidString).fpbackup")
        try BackupArchive.make(vault: other.backupData(), attachments: other.attachmentFilesForBackup()).write(to: url)

        let (session, _) = try await unlocked()
        let opened = try BackupArchive.open(url)
        defer { opened.cleanUp() }
        let items = try await session.items(inBackup: opened.vault, password: Self.password, secretKeyText: key.formatted)
        try session.addRestored(items, attachmentsFolder: opened.attachments, backupVaultID: opened.vault.header.vaultID)
        let ref = try #require(session.item(id: album.id)?.attachments.first)
        #expect(try await session.attachmentData(ref) == data)
        session.storage.deleteAttachment(ref.id)
        #expect(await session.thumbnail(for: ref) != nil) // from the preview alone
    }

    @Test func photosAddedOnTwoDevicesAreKept() {
        var local = album()
        var remote = local
        local.attachments = [AttachmentRef(fileName: "mac.jpg", contentType: "public.jpeg", size: 1)]
        remote.attachments = [AttachmentRef(fileName: "iphone.jpg", contentType: "public.jpeg", size: 1)]
        remote.modifiedAt = local.modifiedAt.addingTimeInterval(10)
        let outcome = SyncMerge.resolve(local: local, remote: remote)
        #expect(Set(outcome.item.attachments.map(\.fileName)) == ["mac.jpg", "iphone.jpg"])
        #expect(outcome.needsUpload)
    }

    @Test func galleryGroupsByMonthAndHidesSensitiveAlbums() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func ref(_ month: Int, _ day: Int) throws -> AttachmentRef {
            AttachmentRef(fileName: "\(month)-\(day)", contentType: "public.jpeg", size: 1,
                          capturedAt: try Date(String(format: "2026-%02d-%02dT12:00:00Z", month, day), strategy: .iso8601))
        }
        var open = album("Aberto"), secret = album("Exames", sensitive: true)
        open.attachments = [try ref(11, 2), try ref(12, 1), try ref(12, 9)]
        secret.attachments = [try ref(10, 1)]
        let months = MediaLibrary.months([open, secret, .login("Banco")], includingSensitive: false, calendar: calendar)
        #expect(months.map(\.title) == ["Dezembro de 2026", "Novembro de 2026"])
        #expect(months.first?.entries.map(\.ref.fileName) == ["12-9", "12-1"])
        #expect(MediaLibrary.months([open, secret], includingSensitive: true, calendar: calendar).count == 3)
        #expect(ItemFormatting.subtitle(of: secret) == "Conteúdo oculto")
        #expect(ItemFormatting.subtitle(of: open) == "3 fotos")
    }

    @Test func videoHasACoverAndADurationAndPlaysFromMemory() async throws {
        let file = try await DemoVault.sampleVideo(seconds: 2)
        defer { MediaTemporary.remove(file) }
        let preview = try #require(await MediaVideo.preview(of: file))
        #expect(abs((preview.duration ?? 0) - 2) < 0.2)
        #expect(MediaImage.decode(preview.jpeg, maximumSide: 480) != nil)

        let (session, _) = try await unlocked()
        let album = album()
        try session.save(album)
        let data = try Data(contentsOf: file)
        let ref = try await session.addAttachment(to: album.id, fileName: "clipe.mov", contentType: "com.apple.quicktime-movie",
                                                  data: data, preview: preview)
        #expect(ref.isVideo && ref.durationText == "0:02")
        #expect(await session.thumbnail(for: ref) != nil)

        // Decrypted bytes only: the original file is gone, so anything read comes from memory.
        MediaTemporary.remove(file)
        let video = MemoryVideo(data: try await session.attachmentData(ref), contentType: ref.contentType)
        #expect(try await video.asset.load(.isPlayable))
        #expect(await MediaVideo.preview(of: video.asset)?.duration == preview.duration)
    }

    @Test func reducedVideoFitsTheLimitOrIsRefused() async throws {
        let file = try await DemoVault.sampleVideo(seconds: 3, side: 1280)
        defer { MediaTemporary.remove(file) }
        let original = MediaVideo.fileSize(file)
        let limit = max(original / 2, 40_000)
        let reduced = try await MediaVideo.reduce(file, limit: limit)
        #expect(MediaVideo.fileSize(reduced) <= limit)
        #expect(abs((await MediaVideo.preview(of: reduced)?.duration ?? 0) - 3) < 0.3) // whole, not cut
        MediaTemporary.remove(reduced)

        await #expect(throws: MediaVideo.VideoError.self) { _ = try await MediaVideo.reduce(file, limit: 100) }
        #expect(FileManager.default.fileExists(atPath: file.path)) // the source is never touched
    }

    @Test func workingCopiesAreDeletedButNeverTheUsersFile() throws {
        let mine = FileManager.default.temporaryDirectory.appending(path: "meu-\(UUID().uuidString).mov")
        try Data("x".utf8).write(to: mine)
        defer { try? FileManager.default.removeItem(at: mine) }
        let copy = try MediaTemporary.copy(mine)
        MediaTemporary.remove(mine)
        MediaTemporary.remove(copy)
        #expect(FileManager.default.fileExists(atPath: mine.path))
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    @Test func wordingAndFilterTellPhotosFromVideos() {
        let photo = AttachmentRef(fileName: "a.heic", contentType: "public.heic", size: 1)
        let video = AttachmentRef(fileName: "b.mp4", contentType: "public.mpeg-4", size: 1, duration: 3_725)
        #expect(MediaLibrary.countText([photo, photo, video]) == "2 fotos e 1 vídeo")
        #expect(MediaLibrary.countText([video]) == "1 vídeo")
        #expect(MediaLibrary.countText([]) == "Vazio")
        #expect(video.durationText == "1:02:05")
        #expect(photo.durationText == nil)
        var item = album()
        item.attachments = [photo, video]
        let videos = MediaLibrary.months([item], includingSensitive: false, filter: .videos).flatMap(\.entries)
        #expect(videos.map(\.ref) == [video])
    }

    @Test func draftKeepsTitleNotesAndPhotos() {
        var item = VaultItem(content: .mediaAlbum(MediaAlbum(title: "Carro", notes: "Seguro")))
        item.attachments = [AttachmentRef(fileName: "a", contentType: "public.jpeg", size: 1)]
        var draft = ItemDraft(item: item)
        draft.title = "Carro novo"
        let saved = draft.item(from: item)
        #expect(saved.content == .mediaAlbum(MediaAlbum(title: "Carro novo", notes: "Seguro")))
        #expect(saved.attachments == item.attachments)
    }
}
