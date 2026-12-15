import Foundation
import PacePupPackKit
import PacePupTelemetry

@main
struct PacePupCLI {
    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "status"

        switch command {
        case "status":
            let asJSON = args.contains("--json")
            let service = SystemTelemetryService()
            _ = service.sampleNow()
            try? await Task.sleep(for: .milliseconds(350))
            let frame = service.sampleNow()

            if asJSON {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                if let data = try? enc.encode(frame), let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            } else {
                let s = frame.snapshot
                let v = frame.vital
                print("PacePup Telemetry Status")
                print("------------------------")
                print(String(format: "CPU     : %.1f%% (User %.1f%% / Sys %.1f%%, %d cores, load %.2f)",
                             s.cpu.totalPercentage, s.cpu.userPercentage, s.cpu.systemPercentage, s.cpu.coreCount, s.cpu.loadAverage1m))
                print(String(format: "Memory  : %.1f%% (%@ / %@, pressure %.0f%%)",
                             s.memory.usedPercentage,
                             StorageStats.formatBytes(s.memory.usedBytes),
                             StorageStats.formatBytes(s.memory.totalBytes),
                             s.memory.pressurePercentage))
                print("Network : Down \(NetworkStats.formatRate(s.network.downloadBytesPerSec)) | Up \(NetworkStats.formatRate(s.network.uploadBytesPerSec))")
                print(String(format: "Storage : %.1f%% (%@ free)",
                             s.storage.usedPercentage,
                             StorageStats.formatBytes(s.storage.availableBytes)))
                print("Thermal : \(s.thermal.rawValue)")
                print("Mood    : \(v.mood.rawValue) (fever=\(String(format: "%.2f", v.feverLevel)), runnerSpeed=\(String(format: "%.2f", v.menuBarRunnerSpeed))x)")
                print("Bubble  : \(v.statusBubbleKo)")
            }

        case "characters":
            let repo = CharacterPackRepository()
            let packs = repo.allPacks
            if args.contains("--json") {
                let manifests = packs.map(\.manifest)
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let data = try? enc.encode(manifests), let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            } else {
                print("Discovered Character Packs (\(packs.count)):")
                for p in packs {
                    let source = p.rootURL?.path ?? "built-in-fallback"
                    print("- \(p.id) (\(p.manifest.displayName())): \(p.manifest.displayTagline()) [\(source)]")
                }
            }

        case "simulate":
            var cpu = 20.0
            var mem = 50.0
            var downMB = 0.5
            var upMB = 0.1
            var thermal: ThermalLevel = .nominal

            var i = 1
            while i < args.count {
                switch args[i] {
                case "--cpu" where i + 1 < args.count:
                    cpu = Double(args[i + 1]) ?? cpu; i += 1
                case "--mem" where i + 1 < args.count:
                    mem = Double(args[i + 1]) ?? mem; i += 1
                case "--down-mbps" where i + 1 < args.count:
                    downMB = Double(args[i + 1]) ?? downMB; i += 1
                case "--up-mbps" where i + 1 < args.count:
                    upMB = Double(args[i + 1]) ?? upMB; i += 1
                case "--thermal" where i + 1 < args.count:
                    thermal = ThermalLevel(rawValue: args[i + 1]) ?? thermal; i += 1
                default:
                    break
                }
                i += 1
            }

            let service = SystemTelemetryService()
            service.simulationOverride = TelemetrySimulationOverride(
                cpuPercentage: cpu,
                memoryPercentage: mem,
                downloadBytesPerSec: downMB * 1_048_576.0,
                uploadBytesPerSec: upMB * 1_048_576.0,
                thermal: thermal
            )
            let frame = service.sampleNow()
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(frame.vital), let text = String(data: data, encoding: .utf8) {
                print(text)
            }

        default:
            print("""
            Usage: pacepup <command> [options]

            Commands:
              status [--json]       Sample live macOS telemetry and evaluated PupVitalState
              characters [--json]   List discovered PacePup character packs
              simulate [--cpu N] [--mem N] [--down-mbps N] [--up-mbps N] [--thermal nominal|fair|serious|critical]
            """)
        }
    }
}
