import Darwin
import FleetOrchestration
import Foundation

@main
struct FleetRun {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--reconcile", arguments.count == 2 {
            do {
                let changed = try WorkflowRunner().reconcile(URL(fileURLWithPath: arguments[1]))
                print("已核对 \(changed) 条任务")
            } catch {
                fputs("\(error.localizedDescription)\n", stderr)
                exit(1)
            }
            return
        }
        if arguments == ["--help"] {
            print("用法 fleet-run <workflow.json> [进度目录] | fleet-run --reconcile <progress.json>")
            return
        }
        guard (1...2).contains(arguments.count) else {
            fputs("用法 fleet-run <workflow.json> [进度目录]\n", stderr)
            exit(2)
        }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: arguments[0]))
            let workflow = try JSONDecoder().decode(Workflow.self, from: data)
            let stateDirectory = arguments.count == 2
                ? URL(fileURLWithPath: arguments[1], isDirectory: true)
                : WorkflowRunner.defaultStateDirectory
            let cancellation = WorkflowCancellation()
            let signals = [SIGINT, SIGTERM].map { number in
                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
                source.setEventHandler { cancellation.request() }
                source.resume()
                return source
            }
            defer { signals.forEach { $0.cancel() } }
            _ = try await WorkflowRunner().run(workflow, stateDirectory: stateDirectory, cancellation: cancellation) { file in
                print("进度文件 \(file.path)")
                fflush(stdout)
            }
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
