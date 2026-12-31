import Foundation
import CoreServices

/// One monitor per pane. The callbacks and the monitor's lifetime are confined to the main queue.
final class DirectoryWatch {
    private var source: DispatchSourceFileSystemObject?
    private var stream: FSEventStreamRef?
    private var timer: DispatchSourceTimer?
    private var path: String?
    private var local = false

    static func isLocal(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
    }

    func start(_ url: URL, local: Bool, change: @escaping () -> Void, poll: @escaping () -> Void) {
        guard path != url.path || self.local != local else { return }
        stop()
        path = url.path
        self.local = local

        // Remote changes may never generate a kernel notification on this Mac.
        // A single timer also covers dropped events and unsupported local filesystems.
        var interval = 3
        if local {
            let fd = open(url.path, O_EVTONLY)
            if fd >= 0 {
                let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                    eventMask: [.write, .rename, .delete, .revoke, .attrib], queue: .main)
                watcher.setEventHandler(handler: change)
                watcher.setCancelHandler { close(fd) }
                source = watcher
                watcher.resume()
            }
            stream = FileEvents.start(url, change: change)
            interval = stream == nil ? 1 : 12
        }
        let clock = DispatchSource.makeTimerSource(queue: .main)
        clock.schedule(deadline: .now() + .seconds(local ? 1 : interval),
                       repeating: .seconds(interval), leeway: .milliseconds(150))
        clock.setEventHandler(handler: poll)
        timer = clock
        clock.resume()
    }

    func stop() {
        path = nil
        source?.cancel()
        source = nil
        timer?.cancel()
        timer = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
    deinit { stop() }
}

// FSEvents reports descendants recursively. Only direct children belong in this pane.
private final class FileEvents {
    let root: String
    let change: () -> Void

    init(_ url: URL, change: @escaping () -> Void) {
        // Foundation shortens /private/var to /var, but FSEvents delivers physical paths.
        if let physical = realpath(url.path, nil) {
            root = String(cString: physical)
            free(physical)
        } else {
            root = url.path
        }
        self.change = change
    }

    static func start(_ url: URL, change: @escaping () -> Void) -> FSEventStreamRef? {
        let events = FileEvents(url, change: change)
        defer { withExtendedLifetime(events) {} }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(events).toOpaque(),
            retain: { pointer in
                _ = Unmanaged<FileEvents>.fromOpaque(pointer!).retain()
                return pointer
            },
            release: { pointer in Unmanaged<FileEvents>.fromOpaque(pointer!).release() },
            copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, pointer, count, rawPaths, eventFlags, _ in
            guard let pointer else { return }
            let events = Unmanaged<FileEvents>.fromOpaque(pointer).takeUnretainedValue()
            let paths = rawPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for i in 0..<count {
                let path = String(cString: paths[i])
                if eventFlags[i] & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                    path == events.root || (path as NSString).deletingLastPathComponent == events.root {
                    events.change()
                    return
                }
            }
        }
        guard let result = FSEventStreamCreate(nil, callback, &context, [events.root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else { return nil }
        FSEventStreamSetDispatchQueue(result, .main)
        guard FSEventStreamStart(result) else {
            FSEventStreamInvalidate(result)
            FSEventStreamRelease(result)
            return nil
        }
        return result
    }
}
