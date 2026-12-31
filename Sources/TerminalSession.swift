import Foundation
import Darwin

enum TerminalResources {
    static var root: URL {
        #if TESTING
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
        #else
        return Bundle.main.resourceURL!
        #endif
    }
}

/// A PTY for terminal I/O and an independent socket for directory changes.
/// All descriptor ownership and event handling is confined to the main queue.
final class TerminalSession {
    var output: ((Data) -> Void)?
    var directoryChanged: ((String) -> Void)?
    var ended: (() -> Void)?
    private(set) var pid: pid_t = 0
    private var terminal: DispatchSourceRead?
    private var control: DispatchSourceRead?
    private var process: DispatchSourceProcess?
    private var paused = false
    func pauseOutput(_ pause: Bool) {
        guard let terminal, pause != paused else { return }
        paused = pause
        if pause { terminal.suspend() } else { terminal.resume() }
    }
    var hasForegroundJob: Bool {
        guard let fd = terminal?.handle else { return false }
        let group = tcgetpgrp(Int32(fd))
        return group > 0 && group != pid
    }
    private var inputQueue = Data()
    private var pendingPath = Data()
    private var pathBuffer = Data()
    private var retry: DispatchWorkItem?

    // Darwin does not give a posix_spawn child a controlling terminal merely
    // by opening the PTY. Claim it in a fresh session before replacing this
    // small bootstrap process with zsh so job control and Ctrl-C work.
    static func enterShellIfRequested() {
        guard CommandLine.arguments.dropFirst().elementsEqual(["--filejieum-pty"]) else { return }
        guard getsid(0) == getpid(), isatty(0) == 1,
              ioctl(0, TIOCSCTTY, 0) == 0 else { perror("TIOCSCTTY"); _exit(126) }
        var args = [strdup("zsh"), strdup("-il"), nil]
        execv("/bin/zsh", &args)
        perror("zsh")
        _exit(127)
    }

    func start(in directory: URL, columns: Int, rows: Int) throws {
        guard pid == 0 else { return }
        var master: Int32 = -1, slave: Int32 = -1
        var name = [CChar](repeating: 0, count: 1024)
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, &name, nil, &size) == 0 else { throw error(errno) }
        var channel: [Int32] = [-1, -1]
        defer {
            close(slave)
            if channel[1] >= 0 { close(channel[1]) }
            if pid == 0 {
                close(master)
                if channel[0] >= 0 { close(channel[0]) }
            }
        }
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &channel) == 0 else { throw error(errno) }
        guard fcntl(master, F_SETFL, O_NONBLOCK) != -1,
              fcntl(channel[0], F_SETFL, O_NONBLOCK) != -1 else { throw error(errno) }
        var yes: Int32 = 1
        guard setsockopt(channel[0], SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0 else { throw error(errno) }

        var actions: posix_spawn_file_actions_t?
        var attr: posix_spawnattr_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_init(&attr))
        defer { posix_spawnattr_destroy(&attr) }
        try check(posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)))
        var mask: sigset_t = 0, signals: sigset_t = 0
        sigemptyset(&mask)
        sigfillset(&signals)
        try check(posix_spawnattr_setsigmask(&attr, &mask))
        try check(posix_spawnattr_setsigdefault(&attr, &signals))
        try check(posix_spawn_file_actions_adddup2(&actions, channel[1], 7))
        try check(posix_spawn_file_actions_addopen(&actions, 0, name, O_RDWR, 0))
        for fd in [1, 2] { try check(posix_spawn_file_actions_adddup2(&actions, 0, Int32(fd))) }
        if #available(macOS 26, *) {
            try check(posix_spawn_file_actions_addchdir(&actions, directory.path))
        } else {
            try check(posix_spawn_file_actions_addchdir_np(&actions, directory.path))
        }

        var env = ProcessInfo.processInfo.environment
        #if TESTING
        env = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "USER": NSUserName()]
        #endif
        env["FJ_ORIGINAL_ZDOTDIR"] = env["ZDOTDIR"] ?? home.path
        env["ZDOTDIR"] = TerminalResources.root.appendingPathComponent("Shell").path
        env["TERM"] = "xterm-256color"
        env["TERM_PROGRAM"] = "FileJieum"
        env["COLORTERM"] = "truecolor"
        env["PWD"] = directory.path
        env["LC_ALL"] = nil
        env["LC_CTYPE"] = "UTF-8"
        if env["LANG"]?.uppercased().contains("UTF-8") != true { env["LANG"] = "en_US.UTF-8" }
        guard let executable = Bundle.main.executableURL?.path else { throw error(ENOENT) }
        var argv = [strdup(executable), strdup("--filejieum-pty"), nil]
        var envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var child: pid_t = 0
        try check(posix_spawn(&child, executable, &actions, &attr, &argv, &envp))
        pid = child
        terminal = observe(master, path: false)
        control = observe(channel[0], path: true)
        let observer = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: .main)
        observer.setEventHandler { [weak self] in
            _ = waitpid(child, nil, WNOHANG)
            guard let self, self.pid == child else { return }
            self.pid = 0
            self.closeStreams()
            self.ended?()
        }
        process = observer
        observer.resume()
    }

    private func check(_ code: Int32) throws { if code != 0 { throw error(code) } }
    private func error(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }

    private func observe(_ fd: Int32, path: Bool) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            var bytes = [UInt8](repeating: 0, count: 32768)
            let n = read(fd, &bytes, bytes.count)
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            guard n > 0 else {
                if path { self.control?.cancel(); self.control = nil }
                else { self.terminal?.cancel(); self.terminal = nil }
                return
            }
            if path {
                self.pathBuffer.append(contentsOf: bytes.prefix(n))
                while let end = self.pathBuffer.firstIndex(of: 0) {
                    let value = String(decoding: self.pathBuffer[..<end], as: UTF8.self)
                    self.pathBuffer.removeSubrange(...end)
                    if value.hasPrefix("/") { self.directoryChanged?(value) }
                }
                if self.pathBuffer.count > 65536 { self.pathBuffer.removeAll() }
            } else {
                self.output?(Data(bytes.prefix(n)))
            }
        }
        source.resume()
        return source
    }

    func resize(columns: Int, rows: Int) {
        guard let fd = terminal?.handle else { return }
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(Int32(fd), TIOCSWINSZ, &size)
    }
    func send(_ data: Data) {
        guard terminal != nil else { return }
        inputQueue.append(data)
        flush()
    }
    func changeDirectory(_ folder: URL) {
        guard control != nil, folder.isFileURL else { return }
        pendingPath.append(contentsOf: folder.path.utf8)
        pendingPath.append(0)
        flush()
    }
    private func flush() {
        guard retry == nil else { return }
        if !pendingPath.isEmpty, let fd = control?.handle {
            let n = pendingPath.withUnsafeBytes { write(Int32(fd), $0.baseAddress, $0.count) }
            if n > 0 { pendingPath.removeFirst(n) }
            else if errno != EAGAIN && errno != EINTR { pendingPath.removeAll() }
        } else { pendingPath.removeAll() }
        if !inputQueue.isEmpty, let fd = terminal?.handle {
            let n = inputQueue.withUnsafeBytes { write(Int32(fd), $0.baseAddress, $0.count) }
            if n > 0 { inputQueue.removeFirst(n) }
            else if errno != EAGAIN && errno != EINTR { inputQueue.removeAll() }
        } else { inputQueue.removeAll() }
        if !inputQueue.isEmpty || !pendingPath.isEmpty {
            let item = DispatchWorkItem { [weak self] in self?.retry = nil; self?.flush() }
            retry = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: item)
        }
    }
    private func closeStreams() {
        pauseOutput(false)
        retry?.cancel()
        terminal?.cancel()
        control?.cancel()
        process?.cancel()
        terminal = nil
        control = nil
        process = nil
        retry = nil
        inputQueue.removeAll()
        pathBuffer.removeAll()
        pendingPath.removeAll()
    }
    func stop() {
        if pid > 0 { kill(pid, SIGHUP) }
        closeStreams()
        pid = 0
    }
    deinit { stop() }
}
