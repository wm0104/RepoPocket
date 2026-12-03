"""Run the production photo copy, ownership, upload limits and cancellation code without Photos access."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("swiftc"), "requires Swift")
class PhotoLibraryBehavior(unittest.TestCase):
    def test_original_bytes_order_names_lifetime_limits_and_cancellation(self):
        source = (ROOT / "RepoPocket/PhotoLibrarySelection.swift").read_text(encoding="utf-8")
        request = (ROOT / "RepoPocket/PhotoLibraryPicker.swift").read_text(encoding="utf-8")
        source += request[request.index("private final class PhotoLibraryFileRequest:"):]
        rules = (ROOT / "RepoPocket/RepoQueue.swift").read_text(encoding="utf-8")
        source += rules.split("struct StreamingBlobHash", 1)[0].replace("import CryptoKit", "")
        view = (ROOT / "RepoPocket/UploadView.swift").read_text(encoding="utf-8")
        source += view[view.index("private final class UploadStaging:"):]
        source += "\nprotocol ObservableObject {}\nstruct AppError: Error { let text: String }\n"
        fixture = r'''
@main struct PhotoFixture {
 static func expect(_ condition: @autoclosure () throws -> Bool) rethrows {
  let value = try condition(); precondition(value)
 }
 static func main() async throws {
  let fm = FileManager.default
  let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: base, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: base) }
  let original = base.appendingPathComponent("provider.HEIC")
  let firstBytes = Data([0, 0, 0, 20] + Array("ftypheic-original".utf8))
  try firstBytes.write(to: original)
  var selection: PhotoLibrarySelection? = try PhotoLibrarySelection()
  try selection!.copy(original, suggestedName: "IMG_0001", preferredExtension: "HEIC", check: {})
  try Data("second-original".utf8).write(to: original)
  try selection!.copy(original, suggestedName: "IMG_0001.HEIC", preferredExtension: "heic", check: {})
  try selection!.copy(original, suggestedName: "img_0001.heic", preferredExtension: "heic", check: {})
  try selection!.copy(original, suggestedName: "../escape", preferredExtension: "HEIC", check: {})
  precondition(selection!.files.map(\.lastPathComponent) == ["IMG_0001.HEIC", "IMG_0001-2.HEIC", "img_0001-3.heic", "provider.HEIC"])
  try expect(try Data(contentsOf: selection!.files[0]) == firstBytes)
  try expect(try Data(contentsOf: selection!.files[1]) == Data("second-original".utf8))
  try fm.removeItem(at: original) // The provider URL expires; owned copies still work.
  let ownedDirectory = selection!.files[0].deletingLastPathComponent()
  let hold = selection!
  selection = nil
  precondition(fm.fileExists(atPath: hold.files[0].path))
  let staging = UploadStaging()
  let staged = try staging.stagePhotos(hold, queuedBytes: 0)
  precondition(staged.count == 4 && staged.map { $0.local!.lastPathComponent } == hold.files.map(\.lastPathComponent))
  try expect(try Data(contentsOf: staged[0].local!) == firstBytes)
  precondition(!fm.fileExists(atPath: hold.files[0].path))
  withExtendedLifetime(hold) { precondition(fm.fileExists(atPath: ownedDirectory.path)) }

  let temporary = base.appendingPathComponent("provider.tmp")
  try firstBytes.write(to: temporary)
  let typed = try PhotoLibrarySelection()
  try typed.copy(temporary, suggestedName: "IMG_0002", preferredExtension: "heic", check: {})
  precondition(typed.files[0].lastPathComponent == "IMG_0002.heic", "borrowed .tmp must not override image type")

  let sourceFile = base.appendingPathComponent("cancel.jpg")
  try Data(repeating: 0x25, count: 800_000).write(to: sourceFile)
  var cancelled: PhotoLibrarySelection? = try PhotoLibrarySelection()
  var checks = 0
  do {
   try cancelled!.copy(sourceFile, suggestedName: "cancel.jpg", preferredExtension: "jpg") {
    checks += 1; if checks == 3 { throw CancellationError() }
   }
   preconditionFailure("cancelled copy accepted")
  } catch is CancellationError {}
  precondition(cancelled!.files.isEmpty)
  try cancelled!.copy(sourceFile, suggestedName: "kept.jpg", preferredExtension: "jpg", check: {})
  let cancelledRoot = cancelled!.files[0].deletingLastPathComponent()
  try expect(try fm.contentsOfDirectory(atPath: cancelledRoot.path) == ["kept.jpg"])
  cancelled = nil
  precondition(!fm.fileExists(atPath: cancelledRoot.path))

  let empty = base.appendingPathComponent("empty.jpg")
  try Data().write(to: empty)
  let invalid = try PhotoLibrarySelection()
  do { try invalid.copy(empty, suggestedName: nil, preferredExtension: "jpg", check: {}); preconditionFailure("empty photo accepted") }
  catch PhotoLibraryError.invalidFile {}
  precondition(invalid.files.isEmpty)

  let oversized = base.appendingPathComponent("large.tiff")
  _ = fm.createFile(atPath: oversized.path, contents: nil)
  let sparse = try FileHandle(forWritingTo: oversized)
  try sparse.truncate(atOffset: 128 * 1024 * 1024 + 1); try sparse.close()
  let rejected = try PhotoLibrarySelection()
  do { try rejected.copy(oversized, suggestedName: nil, preferredExtension: "tiff", check: {}); preconditionFailure("oversize accepted") }
  catch PhotoLibraryError.tooLarge {}
  precondition(rejected.files.isEmpty)

  var limited: PhotoLibrarySelection? = try PhotoLibrarySelection()
  try limited!.copy(sourceFile, suggestedName: "a.jpg", preferredExtension: "jpg", check: {})
  try limited!.copy(sourceFile, suggestedName: "b.jpg", preferredExtension: "jpg", check: {})
  let firstSize = Int64(800_000)
  let failedStage = UploadStaging()
  do { _ = try failedStage.stagePhotos(limited!, queuedBytes: RepoQueue.maximumTotalUploadBytes - firstSize); preconditionFailure("aggregate upload limit ignored") }
  catch {}
  try expect(try fm.contentsOfDirectory(atPath: failedStage.root.path).isEmpty)
  let remainingRoot = limited!.files[1].deletingLastPathComponent()
  limited = nil
  precondition(!fm.fileExists(atPath: remainingRoot.path))
  precondition(fm.fileExists(atPath: sourceFile.path), "must not remove original input")

  let request = PhotoLibraryFileRequest()
  let waiting = Task {
   do {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
     if request.begin(continuation) { request.cancel(); request.finish(.success(())) }
    }
    preconditionFailure("cancelled provider accepted")
   } catch is CancellationError {} catch { preconditionFailure("unexpected error") }
  }
  await waiting.value
  let progress = Progress(totalUnitCount: 10)
  request.setProgress(progress)
  precondition(progress.isCancelled)
  do { try request.check(); preconditionFailure("late callback allowed") } catch is CancellationError {}
  let beforeBegin = PhotoLibraryFileRequest(); beforeBegin.cancel()
  do {
   try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
    precondition(!beforeBegin.begin(continuation))
   }
   preconditionFailure("pre-cancel accepted")
  } catch is CancellationError {}
  print("PASS photo original bytes/order/names, expired provider ownership, partial-copy and batch cleanup, local bounds, upload aggregate rollback, immediate cancellation and late callbacks")
 }
}
'''
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            swift = path / "PhotoFixture.swift"
            swift.write_text(source + fixture, encoding="utf-8")
            executable = path / "photo-fixture"
            subprocess.run(["swiftc", "-parse-as-library", str(swift), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True, timeout=30)


if __name__ == "__main__":
    unittest.main()
