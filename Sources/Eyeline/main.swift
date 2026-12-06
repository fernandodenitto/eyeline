import EyelineCore
import Foundation

// `Eyeline --dump script.md [more.md …]` prints the parsed outline and exits. It is the
// quickest way to check how a script will be read without launching the app.
let arguments = Array(CommandLine.arguments.dropFirst())
if let flag = arguments.firstIndex(of: "--dump") {
    let paths = arguments[(flag + 1)...].filter { !$0.hasPrefix("-") }
    if paths.isEmpty {
        FileHandle.standardError.write(Data("usage: Eyeline --dump <script.md> [...]\n".utf8))
        exit(64)
    }
    var failed = false
    for path in paths {
        guard let data = FileManager.default.contents(atPath: path) else {
            FileHandle.standardError.write(Data("cannot read \(path)\n".utf8))
            failed = true
            continue
        }
        let document = ScriptParser.parse(String(decoding: data, as: UTF8.self))
        print("== \(path)")
        print(document.outline())
        let minutes = Pacing.seconds(forWeight: document.totalWeight, wpm: 140) / 60
        print(String(format: "≈ %.1f min at 140 wpm\n", minutes))
    }
    exit(failed ? 1 : 0)
}

// `Eyeline --follow-audio speech.aiff script.md` runs a recording through the speech
// recogniser and the script aligner and prints the position over time.
if let flag = arguments.firstIndex(of: "--follow-audio") {
    let rest = Array(arguments[(flag + 1)...])
    Task.detached {
        exit(await FollowAudioCommand.run(rest))
    }
    dispatchMain()
}

EyelineApp.main()
