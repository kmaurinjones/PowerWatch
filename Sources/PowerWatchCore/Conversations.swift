import Foundation

// Display data lives only in the current scan. Never encode a conversation into history.
package struct Conversation: Identifiable {
    package enum Turn: String {
        case working = "Working", waiting = "Awaiting input", finished = "Turn finished"
        case stopped = "Interrupted", idle = "Idle", unknown = "Status unknown"
    }
    package let id: String
    package var title: String?
    package var pid = 0
    package var user: Date?, assistant: Date?
    package var userPreview: String?, assistantPreview: String?
    package var turn = Turn.unknown
    package var latest: Date? { [user,assistant].compactMap { $0 }.max() }
    package var pending: Bool { turn == .working || turn == .waiting }

    package init(id: String, title: String?) {
        self.id = id
        self.title = Self.display(title, limit:256)
    }

    private static func display(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let clean = text.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        guard !clean.isEmpty, !clean.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }),
              clean.range(of:#"(?i)://|[a-f0-9]{8}-[a-f0-9-]{27}|(?:claude|chatgpt|openai)\.(?:ai|com)/"#,options:.regularExpression) == nil else { return nil }
        return String(clean.prefix(limit)) + (clean.count > limit ? "…" : "")
    }

    package mutating func read(_ data: Data, codex: Bool, previews: Bool, now: Date) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        let newline = Data([10])
        var end = data.endIndex
        while end > data.startIndex {
            let separator = data.range(of:newline,options:.backwards,in:data.startIndex..<end)
            let start = separator?.upperBound ?? data.startIndex
            defer { end = separator?.lowerBound ?? data.startIndex }
            guard start < end else { continue }
            let line = data[start..<end]
            if codex {
                let prefix = String(decoding:line.prefix(220),as:UTF8.self)
                guard prefix.contains("\"message\"") || prefix.contains("\"task_") || prefix.contains("\"turn_aborted\"") else { continue }
            }
            guard let row = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                  let stamp = row["timestamp"] as? String,
                  let date = iso.date(from:stamp) ?? (try? Date(stamp,strategy:.iso8601)), date <= now,
                  row["isMeta"] as? Bool != true, row["isSidechain"] as? Bool != true else { continue }
            let type = row["type"] as? String
            if codex, type == "event_msg", let event = row["payload"] as? [String:Any], turn == .unknown {
                switch event["type"] as? String {
                case "task_started": turn = .working
                case "task_complete": turn = .finished
                case "turn_aborted": turn = .stopped
                default: break
                }
                continue
            }
            guard let body = row[codex ? "payload" : "message"] as? [String:Any],
                  let role = body["role"] as? String,
                  codex ? (type == "response_item" && body["type"] as? String == "message") : type == role,
                  (role == "user" && user == nil) || (role == "assistant" && assistant == nil) else { continue }
            let blocks = body["content"] as? [[String:Any]]
            let expected = codex ? (role == "user" ? "input_text" : "output_text") : "text"
            guard let text = body["content"] as? String ?? blocks?.first(where: { $0["type"] as? String == expected })?["text"] as? String,
                  !text.isEmpty, !["<system-","<local-command","<command-","<environment_context>","<turn_aborted>","# AGENTS.md instructions"].contains(where:text.hasPrefix) else { continue }
            let preview = previews ? Self.display(String(text.prefix(512)),limit:160) : nil
            if role == "user" { user = date; userPreview = preview }
            else {
                assistant = date
                assistantPreview = preview
                if turn == .unknown && user == nil && (body["phase"] as? String == "final_answer" || body["stop_reason"] as? String == "end_turn") {
                    turn = .finished
                }
            }
            if user != nil && assistant != nil && (!codex || turn != .unknown) { break }
        }
    }
}

package struct ConversationReader {
    private let home: URL
    private var cache = [URL:(Date,Int,Conversation)]()

    package init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    package mutating func scan(_ tasks: [TaskSample], rules: SessionRules, now: Date) -> [Int64:[Conversation]] {
        guard rules.chatLabels != false || rules.chatTimes != false else { cache.removeAll(); return [:] }
        let agents = tasks.filter { $0.valid && ["Claude","Codex"].contains($0.family) }
        let directory = home.appendingPathComponent(".codex/sessions")
        var names = [String:String]()
        if rules.chatLabels != false && agents.contains(where: { $0.family == "Codex" }),
           let index = try? Data(contentsOf:home.appendingPathComponent(".codex/session_index.jsonl"),options:.mappedIfSafe) {
            for line in index.suffix(2_097_152).split(separator:10) {
                guard let row = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                      let id = row["id"] as? String else { continue }
                names[id] = row["thread_name"] as? String
            }
        }
        var result = [Int64:[Conversation]]()
        var fresh = [URL:(Date,Int,Conversation)]()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT:0)
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        for p in agents {
            let codex = p.family == "Codex"
            var sources = [URL:Conversation]()
            var status: String?, prompt: Date?
            if codex {
                for path in Self.openFiles(p, directory:directory) {
                    let id = String(path.deletingPathExtension().lastPathComponent.suffix(36))
                    guard UUID(uuidString:id) != nil else { continue }
                    sources[path] = Conversation(id:id,title:names[id])
                }
            } else {
                let url = home.appendingPathComponent(".claude/sessions/\(p.pid).json")
                guard let data = try? Data(contentsOf:url),
                      let row = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                      row["pid"] as? Int == p.pid, let start = row["procStart"] as? String,
                      let date = formatter.date(from:start), Int64(date.timeIntervalSince1970) == p.start/1_000_000,
                      let id = row["sessionId"] as? String, UUID(uuidString:id) != nil,
                      let cwd = row["cwd"] as? String, cwd.hasPrefix("/") else { continue }
                let project = cwd.replacingOccurrences(of:"[^a-zA-Z0-9]",with:"-",options:.regularExpression)
                let path = home.appendingPathComponent(".claude/projects/\(project)/\(id).jsonl")
                sources[path] = Conversation(id:id,title:rules.chatLabels != false ? row["name"] as? String : nil)
                status = row["status"] as? String
                if let ms = row["promptedAt"] as? Double, ms > 0 && ms <= now.timeIntervalSince1970*1000 {
                    prompt = Date(timeIntervalSince1970:ms/1000)
                }
            }
            for (url,base) in sources {
                var chat = base
                if rules.chatTimes != false {
                    if let attrs = try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
                       attrs.isRegularFile == true, attrs.isSymbolicLink == false,
                       let size = attrs.fileSize, let modified = attrs.contentModificationDate {
                        if let old = cache[url], old.0 == modified, old.1 == size {
                            chat = old.2
                            chat.title = base.title
                        } else if let file = try? FileHandle(forReadingFrom:url) {
                            defer { try? file.close() }
                            let limit = codex ? 4_194_304 : 1_048_576
                            let offset = max(0,size-limit)
                            if (try? file.seek(toOffset:UInt64(offset))) != nil,
                               let data = try? file.read(upToCount:limit) {
                                chat.read(data,codex:codex,previews:rules.chatPreviews == true,now:now)
                            }
                        }
                        fresh[url] = (modified,size,chat)
                    }
                    if let prompt, prompt > (chat.user ?? .distantPast) {
                        if prompt.timeIntervalSince(chat.user ?? .distantPast) > 2 { chat.userPreview = nil }
                        chat.user = prompt
                    }
                    switch status {
                    case "busy","running": chat.turn = .working
                    case "waiting","needs_input": chat.turn = .waiting
                    case "idle" where chat.turn == .unknown: chat.turn = .idle
                    default: break
                    }
                }
                chat.pid = p.pid
                if chat.title != nil || rules.chatTimes != false {
                    result[p.id,default:[]].append(chat)
                }
            }
        }
        cache = fresh
        return result
    }

    private static func openFiles(_ task: TaskSample, directory: URL) -> [URL] {
        let pid = Int32(task.pid)
        let size = proc_pidinfo(pid,PROC_PIDLISTFDS,0,nil,0)
        guard size > 0 && size < 4_194_304 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = Array(repeating:proc_fdinfo(),count:Int(size)/stride+16)
        let bytes = fds.withUnsafeMutableBytes { proc_pidinfo(pid,PROC_PIDLISTFDS,0,$0.baseAddress,Int32($0.count)) }
        guard bytes > 0 else { return [] }
        var paths = [URL]()
        for fd in fds.prefix(Int(bytes)/stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var vnode = vnode_fdinfowithpath()
            let length = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid,fd.proc_fd,PROC_PIDFDVNODEPATHINFO,&vnode,length) == length else { continue }
            let path = withUnsafeBytes(of:&vnode.pvip.vip_path) { String(decoding:$0.prefix(while: { $0 != 0 }),as:UTF8.self) }
            guard path.hasPrefix(directory.path+"/"), path.hasSuffix(".jsonl") else { continue }
            let url = URL(fileURLWithPath:path)
            if url.lastPathComponent.hasPrefix("rollout-") { paths.append(url) }
        }
        var info = proc_bsdinfo()
        let length = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,length) == length,
              Int64(info.pbi_start_tvsec*1_000_000 + info.pbi_start_tvusec) == task.start else { return [] }
        return paths
    }
}
