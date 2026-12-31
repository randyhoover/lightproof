// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import LightproofCore

@main
struct Main {
    static func main() {
        switch Command(arguments: Array(CommandLine.arguments.dropFirst())) {
        case .help:
            print(Command.helpText)
        case .version:
            print(Lightproof.version)
        case .plan(let request):
            run(request, apply: false)
        case .apply(let request):
            run(request, apply: true)
        case .undo(let run, let toTrash):
            undo(run, to: toTrash ? .trash : .reviewFolder)
        case .unknown(let argument):
            // debugDescription escapes control characters before they reach the terminal.
            usageError("unknown argument \(argument.debugDescription)")
        case .misused(let reason):
            usageError(reason)
        }
    }

    private static func run(_ request: Command.Request, apply: Bool) {
        do {
            let roll = try request.roll.map { try RollSheet.read(absolute($0)) }
            let template =
                request.layout
                ?? (roll == nil ? Layout.defaultTemplate : Layout.defaultFilmTemplate)
            let layout = try Layout(template: template, event: request.event, roll: roll)
            let plan = try ImportPlan.make(
                source: absolute(request.source), destination: absolute(request.destination),
                layout: layout, date: request.date, moveSources: request.moveSources,
                roll: roll, using: ExifTool.locate())
            for line in Report.lines(plan) { print(line) }
            if apply { try confirmAndApply(plan) }
        } catch {
            fail("\(error)", status: EXIT_FAILURE)
        }
    }

    private static func confirmAndApply(_ plan: ImportPlan) throws {
        guard plan.hasWork else {
            print("There is nothing to apply.")
            return
        }
        print("Apply this plan? Type yes to go ahead: ", terminator: "")
        fflush(stdout)
        guard readLine() == "yes" else {
            fail("not applied. Nothing was written.", status: EXIT_FAILURE)
        }

        let stop = Interruption()
        let result = try plan.apply(logs: .standard, shouldStop: { stop.isRequested }) { event in
            print(Report.line(event))
            fflush(stdout)
        }
        print(Report.summary(result, of: plan))
        print("To undo: lightproof undo \(Report.quoted(result.run))")
        if !result.isComplete { exit(EXIT_FAILURE) }
    }

    private static func undo(_ run: String?, to target: UndoTarget) {
        do {
            guard let plan = try UndoPlan.make(run: run, logs: .standard) else {
                print("There is nothing to undo.")
                return
            }
            for line in Report.lines(plan, target: target) { print(line) }
            guard plan.hasWork else {
                print("There is nothing to undo.")
                return
            }
            print("Undo this run? Type yes to go ahead: ", terminator: "")
            fflush(stdout)
            guard readLine() == "yes" else {
                fail("not undone. Nothing was changed.", status: EXIT_FAILURE)
            }

            let stop = Interruption()
            let result = try plan.apply(
                to: target, logs: .standard, shouldStop: { stop.isRequested }
            ) { event in
                print(Report.line(event))
                fflush(stdout)
            }
            print(Report.summary(result, of: plan))
            if !result.isComplete { exit(EXIT_FAILURE) }
        } catch {
            fail("\(error)", status: EXIT_FAILURE)
        }
    }

    private static func absolute(_ path: String) -> String {
        path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path
    }

    private static func usageError(_ message: String) -> Never {
        fail("\(message)\nRun 'lightproof --help' for usage.", status: EX_USAGE)
    }

    private static func fail(_ message: String, status: Int32) -> Never {
        FileHandle.standardError.write(Data("lightproof: \(message)\n".utf8))
        exit(status)
    }
}
