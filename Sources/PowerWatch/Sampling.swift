import Foundation
import IOKit
import PowerWatchCore

func sample() -> Reading {
    var r = Reading()
    let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    if battery != 0 {
        defer { IOObjectRelease(battery) }
        var raw: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(battery, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let dict = raw?.takeRetainedValue() as? [String: Any] {
            r.readBattery(dict)
        }
    }
    var length = MemoryLayout<Int32>.size
    if sysctlbyname("kern.memorystatus_vm_pressure_level", &r.pressure, &length, nil, 0) != 0 { r.pressure = 0 }
    var swap = xsw_usage()
    length = MemoryLayout.size(ofValue: swap)
    if sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0 { r.swapMiB = Int(swap.xsu_used / 1048576) }
    let ps = Process(), output = Pipe()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-Aww", "-o", "pid=,ppid=,pcpu=,rss=,uid=,state=,tty=,ucomm=,args="]
    ps.standardOutput = output
    do { try ps.run() } catch { return r }
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    guard ps.terminationStatus == 0 else { return r }
    let traffic = Process(), stream = Pipe()
    traffic.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
    traffic.arguments = ["-P","-L","1","-n","-x","-J","bytes_in,bytes_out"]
    traffic.standardOutput = stream
    traffic.standardError = FileHandle.nullDevice
    var network = [Int:Int]()
    do {
        try traffic.run()
        let data = stream.fileHandleForReading.readDataToEndOfFile()
        traffic.waitUntilExit()
        if traffic.terminationStatus == 0 {
            for line in String(decoding: data, as: UTF8.self).split(separator:"\n") {
                let fields = line.split(separator:",")
                if fields.count == 3, let suffix = fields[0].split(separator:".").last, let id = Int(suffix),
                   let received = Int(fields[1]), let sent = Int(fields[2]) { network[id] = received + sent }
            }
        }
    } catch { network.removeAll() }
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    let tick = Double(base.numer) / Double(base.denom) / 1e9
    let uid = String(getuid())
    let text = String(decoding: bytes, as: UTF8.self)
    var rankings = ""
    for line in text.split(separator: "\n") {
        let f = line.split(maxSplits: 8, whereSeparator: \.isWhitespace)
        guard f.count == 9, let pid = Int32(f[0]), pid != getpid(), pid != ps.processIdentifier else { continue }
        rankings += f.prefix(4).joined(separator:" ") + " " + f.suffix(2).joined(separator:" ") + "\n"
        guard f[4] == uid, let parent = Int(f[1]), let cpu = Double(f[2]), let state = f[5].first else { continue }
        let name = String(f[7].prefix(while: { $0.isLetter || $0.isNumber || "_.-".contains($0) }))
        var info = proc_bsdinfo(), usage = rusage_info_v6()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let known = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_uid == getuid()
        let valid = known && withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) == 0
            }
        }
        let start = known ? Int64(info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec) : 0
        let time = usage.ri_user_time + usage.ri_system_time + usage.ri_child_user_time + usage.ri_child_system_time
        let server = ServerCommand.detect(name,f[8])
        var task = TaskSample(pid:Int(pid), parent:parent, start:start, name:name,
            family:server == nil ? TaskSample.family(name, arguments:f[8]) : "MCP", state:String(state), terminal:f[6] != "??",
            memory:Int(usage.ri_phys_footprint / 1_048_576), cpu:cpu, seconds:valid ? Double(time)*tick : -1,
            read:Int(usage.ri_diskio_bytesread), written:Int(usage.ri_diskio_byteswritten), network:network[Int(pid)])
        task.server = server
        r.tasks.append(task)
    }
    r.readProcesses(rankings, excluding: [])
    r.cpu = r.top.reduce(0) { $0 + $1.cpu } / Double(ProcessInfo.processInfo.activeProcessorCount)
    return r
}

func processCounters(onBattery: Bool) -> ProcessCounters? {
    var info = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
        }
    }
    var base = mach_timebase_info_data_t()
    guard status == 0, mach_timebase_info(&base) == KERN_SUCCESS else { return nil }
    let tick = Double(base.numer) / Double(base.denom) / 1e9
    return ProcessCounters(time: ProcessInfo.processInfo.systemUptime,
                           cpuSeconds: Double(info.ri_user_time + info.ri_system_time) * tick,
                           childSeconds: Double(info.ri_child_user_time + info.ri_child_system_time) * tick,
                           memory: info.ri_phys_footprint, read: info.ri_diskio_bytesread,
                           written: info.ri_diskio_byteswritten, energy: info.ri_energy_nj, battery: onBattery)
}
