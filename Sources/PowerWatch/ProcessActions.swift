import SwiftUI
import PowerWatchCore

extension TaskSample {
    var actionable: Bool {
        valid && pid > 1 && pid != getpid() && state != "Z" && !["loginwindow","WindowServer","launchd"].contains(name)
    }

    func requestQuit() throws {
        guard actionable, let pid = pid_t(exactly:pid) else { throw POSIXError(.EINVAL) }
        let app = NSRunningApplication(processIdentifier:pid)
        var port: mach_port_t = 0
        guard task_name_for_pid(mach_task_self_,pid,&port) == KERN_SUCCESS else { throw POSIXError(.EPERM) }
        defer { mach_port_deallocate(mach_task_self_,port) }
        var token = audit_token_t()
        var count = mach_msg_type_number_t(MemoryLayout<audit_token_t>.size/4)
        let result = withUnsafeMutablePointer(to:&token) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
                task_info(port,task_flavor_t(TASK_AUDIT_TOKEN),$0,&count)
            }
        }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard result == KERN_SUCCESS, token.val.5 == pid,
              proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size) == size,
              info.pbi_uid == getuid(), info.pbi_ruid == getuid(), info.pbi_ppid == parent,
              Int64(info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec) == start,
              info.pbi_status != SZOMB else { throw POSIXError(.ESRCH) }
        if let app, app.activationPolicy == .regular {
            guard !app.isTerminated, app.terminate() else { throw POSIXError(.EPERM) }
        } else if proc_signal_with_audittoken(&token,SIGTERM) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EPERM)
        }
    }
}

extension Monitor {
    func confirmQuit(_ task: TaskSample) {
        guard let group = tracker.groups.first(where:{ $0.members.contains { $0.id == task.id } }),
              !group.protected, task.actionable, !requestedQuits.contains(task.id) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Ask \(task.name) (PID \(task.pid)) to quit?"
        var message = "Only this PID gets a request. Unsaved work can be lost and connected tools may stop or restart."
        if !group.chats.isEmpty { message += "\n\nThis group has \(group.chats.count) linked chats. Quitting could interrupt other conversations." }
        if let server = task.server { message += "\n\n\(server.name) · \(server.launcher ? "launcher" : "server"). Other clients may need this connection." }
        message += rules.learning ? "\n\nCancel counts as a strong hint to keep it. A sent request counts as Quit." : "\n\nLearning is off. No choice will be saved."
        alert.informativeText = message
        alert.addButton(withTitle:"Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle:"Quit PID \(task.pid)").hasDestructiveAction = true
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            feedback(task,.cancelled)
            return
        }
        guard response == .alertSecondButtonReturn else { return }
        do {
            guard let current = tracker.groups.first(where:{ $0.id == group.id }), !current.protected,
                  current.members.contains(where:{ $0.id == task.id && $0.actionable }),
                  Set(current.chats.map(\.id)) == Set(group.chats.map(\.id))
            else { throw POSIXError(.ESRCH) }
            try task.requestQuit()
            requestedQuits.insert(task.id)
            feedback(task,.quit)
        } catch {
            alert.messageText = "No quit request sent"
            alert.informativeText = "The process may have changed or macOS blocked the request. Check again after the next scan.\n\n\(error.localizedDescription)"
            alert.buttons.last?.isHidden = true
            alert.buttons.first?.title = "OK"
            alert.runModal()
        }
    }
}

struct ProcessActions: View {
    @ObservedObject var model: Monitor
    let task: TaskSample
    let locked: Bool

    var body: some View {
        let choice = model.tracker.choices[task.id]?.choice
        if model.requestedQuits.contains(task.id) {
            Text("Quit requested").font(.caption).foregroundStyle(.secondary)
                .help("The process may stay open. The next scheduled check updates this row.")
        } else if task.actionable && !locked {
            HStack(spacing:5) {
                if model.rules.learning {
                    Button(choice == .keep ? "Kept" : "Keep") { model.feedback(task,.keep) }
                        .disabled(choice == .keep)
                        .help("Record Keep for this PID. Its group stays out of cleanup suggestions while the choice is saved. You can still quit it.")
                }
                Button("Quit…") { model.confirmQuit(task) }
                    .help("Confirm before asking PID \(task.pid) to quit. This may interrupt other work. PowerWatch never force quits.")
            }.controlSize(.small).buttonStyle(.bordered).fixedSize()
        } else {
            Text(locked ? "Locked" : "Unavailable").font(.caption).foregroundStyle(.secondary)
                .help(locked ? "Unlock this group in Processes to allow actions." : "This process has exited, lacks reliable counters or can’t be targeted.")
        }
    }
}
