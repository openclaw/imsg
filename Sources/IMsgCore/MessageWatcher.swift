import Foundation

#if os(macOS)
  import Darwin
#endif

public struct MessageWatcherConfiguration: Sendable, Equatable {
  public var debounceInterval: TimeInterval
  public var fallbackPollInterval: TimeInterval?
  public var batchLimit: Int
  public var bufferLimit: Int {
    didSet {
      bufferLimit = Self.clampBufferLimit(bufferLimit)
    }
  }
  /// When true, reaction events (tapback add/remove) are included in the stream
  public var includeReactions: Bool
  /// Maximum wait for new-message attachment files; zero emits immediately.
  public var attachmentWaitTimeout: TimeInterval

  public init(
    debounceInterval: TimeInterval = 0.25,
    fallbackPollInterval: TimeInterval? = 5,
    batchLimit: Int = 100,
    bufferLimit: Int = 256,
    includeReactions: Bool = false,
    attachmentWaitTimeout: TimeInterval = 0
  ) {
    self.debounceInterval = debounceInterval
    self.fallbackPollInterval = fallbackPollInterval
    self.batchLimit = batchLimit
    self.bufferLimit = Self.clampBufferLimit(bufferLimit)
    self.includeReactions = includeReactions
    self.attachmentWaitTimeout = attachmentWaitTimeout
  }

  private static func clampBufferLimit(_ value: Int) -> Int {
    min(max(value, 1), 4096)
  }
}

public struct MessageWatcherOverflowError: Error, Sendable, Equatable {
  public let resumeAfterRowID: Int64

  public init(resumeAfterRowID: Int64) {
    self.resumeAfterRowID = resumeAfterRowID
  }
}

public final class MessageWatcher: Sendable {
  private let store: MessageStore
  private let didPoll: @Sendable () -> Void
  private let willYield: (@Sendable (Message) -> Void)?

  public init(store: MessageStore) {
    self.store = store
    self.didPoll = {}
    self.willYield = nil
  }

  init(
    store: MessageStore,
    didPoll: @escaping @Sendable () -> Void,
    willYield: (@Sendable (Message) -> Void)? = nil
  ) {
    self.store = store
    self.didPoll = didPoll
    self.willYield = willYield
  }

  /// Streams new rows and mutation snapshots. ROWID replay covers insertions only;
  /// refresh history after reconnecting to reconcile edits and unsends.
  public func stream(
    chatID: Int64? = nil,
    sinceRowID: Int64? = nil,
    configuration: MessageWatcherConfiguration = MessageWatcherConfiguration(),
    filter: MessageFilter = MessageFilter()
  ) -> AsyncThrowingStream<Message, Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingOldest(configuration.bufferLimit)) {
      continuation in
      let state = WatchState(
        store: store,
        chatID: chatID,
        sinceRowID: sinceRowID,
        configuration: configuration,
        filter: filter,
        didPoll: didPoll,
        willYield: willYield,
        continuation: continuation
      )
      state.start()
      continuation.onTermination = { _ in
        state.stop()
      }
    }
  }
}

private enum MessageYieldDecision {
  case yield
  case retry
  case skip
}

private final class WatchState: @unchecked Sendable {
  private static let unresolvedChatRetryLimit = 20

  private let store: MessageStore
  private let chatID: Int64?
  private let configuration: MessageWatcherConfiguration
  private let filter: MessageFilter
  private let didPoll: @Sendable () -> Void
  private let willYield: (@Sendable (Message) -> Void)?
  private let continuation: AsyncThrowingStream<Message, Error>.Continuation
  private let queue = DispatchQueue(label: "imsg.watch", qos: .userInitiated)

  private var mutationDatabaseVersion: MessageDatabaseVersion?
  private var mutationStamps: [Int64: MessageMutationStamp] = [:]
  private var cursor: Int64
  private var resumeAfterRowID: Int64
  private var urlBalloonDedupe = URLBalloonDedupeState()
  #if os(macOS)
    private struct FileWatchIdentity: Equatable {
      let device: UInt64
      let inode: UInt64
    }

    private struct FileWatchRegistration {
      let source: DispatchSourceFileSystemObject
      let identity: FileWatchIdentity
    }

    private var fileSources: [String: FileWatchRegistration] = [:]
    private var directorySource: DispatchSourceFileSystemObject?
  #endif
  private var pending = false
  private var stopped = false
  private var unresolvedChatAttempts: [Int64: Int] = [:]
  private var attachmentWait = AttachmentWaitState()

  init(
    store: MessageStore,
    chatID: Int64?,
    sinceRowID: Int64?,
    configuration: MessageWatcherConfiguration,
    filter: MessageFilter,
    didPoll: @escaping @Sendable () -> Void,
    willYield: (@Sendable (Message) -> Void)?,
    continuation: AsyncThrowingStream<Message, Error>.Continuation
  ) {
    self.store = store
    self.chatID = chatID
    self.configuration = configuration
    self.filter = filter
    self.didPoll = didPoll
    self.willYield = willYield
    self.continuation = continuation
    self.cursor = sinceRowID ?? 0
    self.resumeAfterRowID = sinceRowID ?? 0
  }

  func start() {
    queue.async {
      do {
        self.mutationStamps = try self.store.mutationStamps(chatID: self.chatID)
        if self.cursor == 0 {
          self.cursor = try self.store.maxRowID()
          self.resumeAfterRowID = self.cursor
        }
        #if os(macOS)
          self.refreshFileSources()
          self.installDirectorySource()
        #endif
        self.poll()
        self.scheduleFallbackPoll()
      } catch {
        self.finish(throwing: error)
      }
    }
  }

  func stop() {
    queue.async {
      self.stopSources()
    }
  }

  #if os(macOS)
    private var watchedFilePaths: [String] {
      [store.path, store.path + "-wal", store.path + "-shm"]
    }

    private var watchDirectoryPath: String? {
      guard store.path.hasPrefix("/") else { return nil }
      let directoryPath = URL(fileURLWithPath: store.path).deletingLastPathComponent().path
      var isDirectory: ObjCBool = false
      guard
        !directoryPath.isEmpty,
        FileManager.default.fileExists(atPath: directoryPath, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        return nil
      }
      return directoryPath
    }

    private func refreshFileSources() {
      if stopped { return }

      for path in watchedFilePaths {
        guard let currentIdentity = fileIdentity(path: path) else {
          if let registration = fileSources.removeValue(forKey: path) {
            registration.source.cancel()
          }
          continue
        }

        if let registration = fileSources[path] {
          if registration.identity == currentIdentity {
            continue
          }
          registration.source.cancel()
          fileSources[path] = nil
        }

        if let source = makeSource(path: path) {
          fileSources[path] = FileWatchRegistration(source: source, identity: currentIdentity)
        }
      }
    }

    private func installDirectorySource() {
      guard directorySource == nil, let path = watchDirectoryPath else { return }
      guard let source = makeSource(path: path) else { return }
      directorySource = source
    }

    private func fileIdentity(path: String) -> FileWatchIdentity? {
      var info = stat()
      guard stat(path, &info) == 0 else { return nil }
      return FileWatchIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
    }

    private func makeSource(path: String) -> DispatchSourceFileSystemObject? {
      let fd = open(path, O_EVTONLY)
      guard fd >= 0 else { return nil }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd,
        eventMask: [.write, .extend, .rename, .delete],
        queue: queue
      )
      source.setEventHandler { [weak self] in
        self?.refreshFileSources()
        self?.schedulePoll()
      }
      source.setCancelHandler {
        close(fd)
      }
      source.resume()
      return source
    }
  #endif

  private func schedulePoll(after delay: TimeInterval? = nil) {
    if stopped { return }
    if pending { return }
    pending = true
    let delay = delay ?? configuration.debounceInterval
    queue.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self else { return }
      if self.stopped { return }
      self.pending = false
      self.poll()
    }
  }

  private func scheduleFallbackPoll() {
    guard let interval = configuration.fallbackPollInterval, interval > 0 else { return }
    queue.asyncAfter(deadline: .now() + interval) { [weak self] in
      guard let self, !self.stopped else { return }
      #if os(macOS)
        self.refreshFileSources()
      #endif
      self.poll()
      self.scheduleFallbackPoll()
    }
  }

  private func poll() {
    if stopped { return }
    defer { didPoll() }
    do {
      try pollMutations()
      guard !stopped else { return }
      let previousCursor = cursor
      let batch = try store.messagesAfterBatch(
        afterRowID: cursor,
        chatID: chatID,
        limit: configuration.batchLimit,
        includeReactions: configuration.includeReactions
      )
      for message in batch.messages {
        switch yieldDecision(for: message) {
        case .yield:
          break
        case .retry:
          return
        case .skip:
          continue
        }
        if filter.allows(message),
          try attachmentWait.shouldWait(
            for: message, store: store, timeout: configuration.attachmentWaitTimeout)
        {
          schedulePoll(after: 0.1)
          return
        }
        cursor = max(cursor, message.rowID)
        // Commit dedupe only for rows reached after chat resolution; later rows must survive retries.
        if store.isURLPreviewBalloon(message), urlBalloonDedupe.shouldSkip(message) { continue }
        guard filter.allows(message) else { continue }
        willYield?(message)
        switch continuation.yield(message) {
        case .enqueued:
          // This is the last cursor guaranteed to reach the consumer if a later yield overflows.
          resumeAfterRowID = message.rowID
        case .dropped:
          finish(throwing: MessageWatcherOverflowError(resumeAfterRowID: resumeAfterRowID))
          return
        case .terminated:
          stopSources()
          return
        @unknown default:
          stopSources()
          return
        }
      }
      cursor = max(cursor, batch.maxScannedRowID)
      if cursor > previousCursor {
        // Drain in bounded turns so cancellation can run without waiting for the fallback timer.
        queue.async { self.poll() }
      }
    } catch {
      finish(throwing: error)
    }
  }

  private func pollMutations() throws {
    guard configuration.batchLimit > 0 else { return }
    let version = try store.mutationDatabaseVersion()
    guard version != mutationDatabaseVersion else { return }
    let current = try store.mutationStamps(chatID: chatID)
    mutationStamps = mutationStamps.filter { current[$0.key] != nil }
    // Capture every not-yet-emitted row before the bounded update loop can return.
    for (rowID, stamp) in current where rowID > cursor {
      mutationStamps[rowID] = stamp
    }
    var processed = 0
    for rowID in current.keys.sorted() {
      guard let stamp = current[rowID], stamp != mutationStamps[rowID] else { continue }
      // Rows still ahead of the creation cursor will be emitted with their current content.
      guard rowID <= cursor else { continue }
      if processed >= configuration.batchLimit {
        queue.async { self.poll() }
        return
      }
      processed += 1
      guard
        let (loadedMessage, actualStamp) = try store.mutationMessage(rowID: rowID, chatID: chatID)
      else {
        mutationStamps[rowID] = stamp
        continue
      }
      var message = loadedMessage
      // Wait for late chat joins just as the creation path does.
      guard message.chatID > 0 else { continue }
      let event = actualStamp.event(since: mutationStamps[rowID])
      mutationStamps[rowID] = actualStamp
      guard let event, filter.allows(message),
        configuration.includeReactions || !message.isReaction
      else { continue }
      message.mutationEvent = event
      switch continuation.yield(message) {
      case .enqueued:
        break
      case .dropped:
        finish(throwing: MessageWatcherOverflowError(resumeAfterRowID: resumeAfterRowID))
        return
      case .terminated:
        stopSources()
        return
      @unknown default:
        stopSources()
        return
      }
    }
    mutationDatabaseVersion = version
  }

  private func finish(throwing error: Error) {
    stopSources()
    continuation.finish(throwing: error)
  }

  private func stopSources() {
    guard !stopped else { return }
    stopped = true
    #if os(macOS)
      for registration in fileSources.values {
        registration.source.cancel()
      }
      fileSources.removeAll()
      directorySource?.cancel()
      directorySource = nil
    #endif
  }

  private func yieldDecision(for message: Message) -> MessageYieldDecision {
    guard message.chatID <= 0 else {
      unresolvedChatAttempts.removeValue(forKey: message.rowID)
      return .yield
    }

    let attempts = (unresolvedChatAttempts[message.rowID] ?? 0) + 1
    unresolvedChatAttempts[message.rowID] = attempts
    if attempts <= Self.unresolvedChatRetryLimit {
      schedulePoll()
      return .retry
    }

    unresolvedChatAttempts.removeValue(forKey: message.rowID)
    if message.rowID > cursor {
      cursor = message.rowID
    }
    return .skip
  }
}
