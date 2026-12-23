import CZstd
import Foundation

public enum ReadError: Error { case open(String), sqlite(String) }

/// Streams complete lines out of a plain or zstd-compressed JSONL file.
enum LineReader {
    /// Returns the byte offset just past the last complete line (plain files only; 0 for zstd).
    static func forEachLine(path: String, from offset: Int64 = 0, zstd: Bool,
                            _ body: (UnsafeRawBufferPointer) -> Void) throws -> Int64 {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw ReadError.open(path) }
        defer { close(fd) }
        if offset > 0 { lseek(fd, offset, SEEK_SET) }

        var lines = LineBuffer()
        defer { lines.free() }
        let chunk = 1 << 20
        let inBuf = Pages.map(chunk)
        defer { Pages.unmap(inBuf, chunk) }
        var consumed = offset

        if !zstd {
            while true {
                let n = read(fd, inBuf, chunk)
                if n <= 0 { break }
                lines.append(inBuf, n)
                consumed += Int64(lines.drain(body))
            }
            return consumed
        }

        guard let stream = czstd_create_dstream() else { throw ReadError.open(path) }
        defer { ZSTD_freeDStream(stream) }
        let outBuf = Pages.map(chunk)
        defer { Pages.unmap(outBuf, chunk) }
        reading: while true {
            let n = read(fd, inBuf, chunk)
            if n <= 0 { break }
            var input = ZSTD_inBuffer(src: inBuf, size: n, pos: 0)
            var full = false
            while input.pos < input.size || full {
                var output = ZSTD_outBuffer(dst: outBuf, size: chunk, pos: 0)
                let r = ZSTD_decompressStream(stream, &output, &input)
                // A frame still being written ends in an error; what decoded so far is valid.
                if ZSTD_isError(r) != 0 { break reading }
                full = output.pos == output.size
                lines.append(outBuf, output.pos)
                _ = lines.drain(body)
            }
        }
        lines.finish(body)
        return 0
    }
}

/// Buffers straight from the kernel: malloc would keep hundreds of megabytes of them after a long scan.
enum Pages {
    static func map(_ n: Int) -> UnsafeMutableRawPointer {
        let p = mmap(nil, n, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let p, p != MAP_FAILED else { fatalError("out of memory") }
        return p
    }
    static func unmap(_ p: UnsafeMutableRawPointer, _ n: Int) { munmap(p, n) }
}

/// One growable buffer whose contents do not survive growing.
struct PageBuffer {
    private(set) var base = Pages.map(1 << 20)
    private var capacity = 1 << 20

    mutating func reserve(_ n: Int) {
        guard n > capacity else { return }
        Pages.unmap(base, capacity)
        while capacity < n { capacity *= 2 }
        base = Pages.map(capacity)
    }

    func free() { Pages.unmap(base, capacity) }
}

private struct LineBuffer {
    private var base = Pages.map(1 << 21)
    private var capacity = 1 << 21
    private var count = 0
    private var scanned = 0

    mutating func append(_ p: UnsafeRawPointer, _ n: Int) {
        if count + n > capacity {
            var c = capacity
            while c < count + n { c *= 2 }
            let b = Pages.map(c)
            b.copyMemory(from: base, byteCount: count)
            Pages.unmap(base, capacity)
            base = b
            capacity = c
        }
        (base + count).copyMemory(from: p, byteCount: n)
        count += n
    }

    /// Emits every complete line and returns how many bytes they took.
    mutating func drain(_ body: (UnsafeRawBufferPointer) -> Void) -> Int {
        var start = 0
        while scanned < count, let nl = memchr(base + scanned, 10, count - scanned) {
            let end = UnsafeRawPointer(nl) - UnsafeRawPointer(base)
            if end > start { body(UnsafeRawBufferPointer(start: base + start, count: end - start)) }
            start = end + 1
            scanned = start
        }
        if start > 0 {
            memmove(base, base + start, count - start)
            count -= start
        }
        scanned = count
        return start
    }

    mutating func finish(_ body: (UnsafeRawBufferPointer) -> Void) {
        if count > 0 { body(UnsafeRawBufferPointer(start: base, count: count)) }
        count = 0
        scanned = 0
    }

    func free() { Pages.unmap(base, capacity) }
}

extension UnsafeRawBufferPointer {
    func contains(_ needle: StaticString, within limit: Int = .max) -> Bool {
        memmem(baseAddress!, Swift.min(count, limit), needle.utf8Start, needle.utf8CodeUnitCount) != nil
    }

    /// The time a Codex line begins with, without reading the rest of what may be megabytes.
    var stamp: String? {
        guard count > 40, contains("{\"timestamp\":\"", within: 14) else { return nil }
        let text = UnsafeRawBufferPointer(rebasing: self[14..<40])
        return text.firstIndex(of: 34).map { String(decoding: text[..<$0], as: UTF8.self) }
    }

    func json() -> [String: Any]? {
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: baseAddress!), count: count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

extension [String: Any] {
    func int(_ k: String) -> Int64 { (self[k] as? NSNumber)?.int64Value ?? 0 }
    func str(_ k: String) -> String? { self[k] as? String }
    func dict(_ k: String) -> [String: Any]? { self[k] as? [String: Any] }
}

/// Parses `2026-12-22T04:16:25.578Z`, the only shape these clients write, far faster than ISO8601DateFormatter.
func epoch(_ s: String?) -> Int64? {
    guard let s else { return nil }
    let u = Array(s.utf8)
    guard u.count >= 20, u[4] == 45, u[10] == 84, u.last == 90 else { return nil }
    func n(_ a: Int, _ b: Int) -> Int { u[a..<b].reduce(0) { $0 * 10 + Int($1) - 48 } }
    var t = tm()
    t.tm_year = Int32(n(0, 4) - 1900)
    t.tm_mon = Int32(n(5, 7) - 1)
    t.tm_mday = Int32(n(8, 10))
    t.tm_hour = Int32(n(11, 13))
    t.tm_min = Int32(n(14, 16))
    t.tm_sec = Int32(n(17, 19))
    return Int64(timegm(&t))
}

/// The same in milliseconds.
func epochMS(_ s: String?) -> Int64? {
    guard let s, let t = epoch(s) else { return nil }
    let digits = s.utf8.dropFirst(20).prefix(3).prefix { (48...57).contains($0) }
    return t * 1000 + (digits.count == 3 ? digits.reduce(0) { $0 * 10 + Int64($1) - 48 } : 0)
}
