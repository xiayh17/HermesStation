import Foundation

/// 基于 DispatchSource 的本地文件/目录变更监听，取代周期性全量轮询。
///
/// 设计要点：
/// - 目录监听捕获原子替换（rename 落盘，如 gateway_state.json）与新建/删除；
/// - 文件监听捕获就地追加（如 state.db-wal）；文件被原子替换后自动重挂；
/// - 事件经 debounce 合并后回调一次；回调在内部队列，调用方自行切线程。
public final class FileWatcher: @unchecked Sendable {
    public typealias ChangeHandler = @Sendable () -> Void

    private let queue = DispatchQueue(label: "ai.hermes.station.filewatcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let onChange: ChangeHandler

    private var directorySources: [String: DispatchSourceFileSystemObject] = [:]
    private var fileSources: [String: DispatchSourceFileSystemObject] = [:]
    private var directoryPaths: Set<String> = []
    private var filePaths: Set<String> = []
    private var debounceWorkItem: DispatchWorkItem?
    private var isCancelled = false

    public init(debounce: TimeInterval = 0.5, onChange: @escaping ChangeHandler) {
        self.debounceInterval = debounce
        self.onChange = onChange
    }

    deinit {
        // 同步清理，绝不在析构期 dispatch 捕获 self 的 block（否则 self 会在 deinit
        // 后被 async block 强引用，触发 "deallocated with non-zero retain count"）。
        // 此时不会有 in-flight 的 strong-self block（其余 async 均 [weak self]），queue 空闲，直接取消安全。
        isCancelled = true
        for source in directorySources.values { source.cancel() }
        for source in fileSources.values { source.cancel() }
        debounceWorkItem?.cancel()
    }

    /// 设置监听集合（覆盖式）。不存在的路径会在其父目录出现事件时自动补挂。
    public func watch(directories: [URL], files: [URL]) {
        queue.async { [weak self] in
            guard let self else { return }
            self.directoryPaths = Set(directories.map(\.path))
            self.filePaths = Set(files.map(\.path))
            self.rebuildSources()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isCancelled = true
            for source in self.directorySources.values { source.cancel() }
            for source in self.fileSources.values { source.cancel() }
            self.directorySources.removeAll()
            self.fileSources.removeAll()
            self.debounceWorkItem?.cancel()
        }
    }

    // MARK: - Internals (queue-confined)

    private func rebuildSources() {
        guard !isCancelled else { return }
        for (path, source) in directorySources where !directoryPaths.contains(path) {
            source.cancel()
            directorySources.removeValue(forKey: path)
        }
        for (path, source) in fileSources where !filePaths.contains(path) {
            source.cancel()
            fileSources.removeValue(forKey: path)
        }
        for path in directoryPaths where directorySources[path] == nil {
            armDirectory(path)
        }
        for path in filePaths where fileSources[path] == nil {
            armFile(path)
        }
    }

    private func armDirectory(_ path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .link, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = source.data
            if events.contains(.rename) || events.contains(.delete) {
                source.cancel()
                self.directorySources.removeValue(forKey: path)
            }
            self.scheduleChange()
        }
        source.setCancelHandler {
            close(fd)
        }
        directorySources[path] = source
        source.resume()
    }

    private func armFile(_ path: String) {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .link, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let events = source.data
            if events.contains(.rename) || events.contains(.delete) {
                // 文件被原子替换/删除：释放旧 inode，等 debounce 后重挂新文件。
                source.cancel()
                self.fileSources.removeValue(forKey: path)
            }
            self.scheduleChange()
        }
        source.setCancelHandler {
            close(fd)
        }
        fileSources[path] = source
        source.resume()
    }

    private func scheduleChange() {
        guard !isCancelled else { return }
        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.isCancelled else { return }
            // 补挂：新出现的文件/目录、被原子替换后的新 inode。
            self.rebuildSources()
            self.onChange()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }
}
