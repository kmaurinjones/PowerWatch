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
    ps.arguments = ["-Aww", "-o", "pid=,ppid=,pcpu=,rss=,ucomm=,args="]
    ps.standardOutput = output
    do { try ps.run() } catch { return r }
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    guard ps.terminationStatus == 0 else { return r }
    r.readProcesses(String(decoding: bytes, as: UTF8.self), excluding: [String(getpid()), String(ps.processIdentifier)])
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
