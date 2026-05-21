import Foundation

/// Watches a single file and invokes `onChange` whenever it is modified or
/// atomically replaced. Most editors save by writing a temp file and renaming
/// it over the target, which deletes the watched inode — so on a delete or
/// rename the watch is torn down and re-armed against the new file.
///
/// The dispatch source runs on the main queue, the same thread that services
/// the event tap, so `onChange` never races the debouncer's state.
final class ConfigWatcher {
    private let path: String
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?

    init(url: URL, onChange: @escaping () -> Void) {
        self.path = url.path
        self.onChange = onChange
    }

    /// Begin watching.
    func start() {
        arm()
    }

    private func arm() {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else {
            // File absent (e.g. mid atomic-replace) — retry shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.arm()
            }
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = self.source?.data ?? []
            self.onChange()
            // An atomic replace removes the inode we hold; re-arm on the new file.
            if events.contains(.delete) || events.contains(.rename) {
                self.source?.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.arm()
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }
}
