import Foundation

/// Incrementally aggregates token usage from Claude Code transcript JSONL
/// files. Each snapshot() call rescans only files whose size/mtime changed,
/// parsing just the appended tail. Dedup state and file offsets persist to
/// a cache file so relaunches don't reparse gigabytes.
actor TokenScanner {
    private struct FileState: Codable {
        var mtime: TimeInterval
        var size: Int
        var parsedBytes: Int
    }

    private struct Cache: Codable {
        var files: [String: FileState] = [:]
        var entries: [String: ParsedTokenUsage] = [:]
    }

    /// Files whose mtime is older than this can't contribute to today.
    private static let staleFileAge: TimeInterval = 2 * 86_400

    private let roots: [String]
    private let cachePath: String
    private var cache: Cache?

    init(roots: [String]? = nil, cachePath: String? = nil) {
        self.roots = roots ?? [LocalFiles.claudeDirectory.appending(path: "projects").path]
        self.cachePath = cachePath ?? URL.cachesDirectory.appending(path: "Claudio/token-scan.json").path
    }

    func snapshot() -> TokenUsageSnapshot {
        var cache = loadCache()
        let manager = FileManager.default
        let now = Date()

        var changed = false
        for root in roots {
            guard let enumerator = manager.enumerator(atPath: root) else { continue }
            for case let relative as String in enumerator where relative.hasSuffix(".jsonl") {
                if Task.isCancelled { return .empty }
                let path = "\(root)/\(relative)"
                guard URL(fileURLWithPath: path).isRegularLocalFile,
                      let attrs = try? manager.attributesOfItem(atPath: path),
                      let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970,
                      let size = (attrs[.size] as? NSNumber)?.intValue else { continue }

                if now.timeIntervalSince1970 - mtime > Self.staleFileAge { continue }

                let prior = cache.files[path]
                if let prior, prior.mtime == mtime, prior.size == size { continue }

                // Rewritten/truncated files reparse from zero.
                let offset = prior.flatMap { size > $0.size && $0.parsedBytes >= 0 ? $0.parsedBytes : nil } ?? 0
                let parsedUpTo = parseTail(path: path, from: offset, into: &cache.entries)
                changed = true
                cache.files[path] = FileState(mtime: mtime, size: size, parsedBytes: parsedUpTo)
            }
        }

        let count = cache.files.count + cache.entries.count
        cache.files = cache.files.filter { now.timeIntervalSince1970 - $0.value.mtime <= Self.staleFileAge }
        pruneOldEntries(&cache, now: now)
        self.cache = cache
        if changed || count != cache.files.count + cache.entries.count { saveCache(cache) }
        return aggregate(cache, now: now)
    }

    // MARK: - Parsing

    /// Parses complete lines in [from, EOF); returns the byte offset just
    /// past the last newline so a partial trailing line is re-read next pass.
    private func parseTail(path: String, from offset: Int,
                           into entries: inout [String: ParsedTokenUsage]) -> Int {
        guard let handle = FileHandle(forReadingAtPath: path) else { return offset }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return offset }

        var pending = Data()
        var consumed = offset
        var readBytes = offset
        var oversized = false
        while !Task.isCancelled, let chunk = try? handle.read(upToCount: 128 * 1024), !chunk.isEmpty {
            var start = chunk.startIndex
            while let end = chunk[start...].firstIndex(of: 0x0a) {
                if !oversized && pending.count + end - start <= TokenLineParser.maxLineBytes {
                    pending.append(chunk[start..<end])
                    if let parsed = TokenLineParser.parse(pending, calendar: .current) {
                        entries[parsed.dedupKey] = parsed
                    }
                }
                pending.removeAll(keepingCapacity: true)
                oversized = false
                start = end + 1
                consumed = readBytes + start
            }
            readBytes += chunk.count
            if pending.count + chunk.count - start > TokenLineParser.maxLineBytes { oversized = true }
            if !oversized { pending.append(chunk[start...]) }
        }
        return consumed
    }

    // MARK: - Aggregation

    private func aggregate(_ cache: Cache, now: Date) -> TokenUsageSnapshot {
        let today = TokenLineParser.day(from: now, calendar: .current)
        var perModel: [String: TokenCounts] = [:]
        var total = TokenCounts()
        for entry in cache.entries.values where entry.day == today {
            perModel[entry.model, default: TokenCounts()].add(entry.counts)
            total.add(entry.counts)
        }
        return TokenUsageSnapshot(today: perModel, todayTotal: total)
    }

    private func pruneOldEntries(_ cache: inout Cache, now: Date) {
        let today = TokenLineParser.day(from: now, calendar: .current)
        let yesterday = TokenLineParser.day(from: now.addingTimeInterval(-86_400), calendar: .current)
        cache.entries = cache.entries.filter { $0.value.day == today || $0.value.day == yesterday }
    }

    // MARK: - Cache persistence

    private func loadCache() -> Cache {
        if let cache { return cache }
        guard let data = FileManager.default.contents(atPath: cachePath),
              let decoded = try? JSONDecoder().decode(Cache.self, from: data) else {
            return Cache()
        }
        return decoded
    }

    private func saveCache(_ cache: Cache) {
        let url = URL(fileURLWithPath: cachePath)
        if let data = try? JSONEncoder().encode(cache) {
            try? LocalFiles.write(data, to: url)
        }
    }
}
