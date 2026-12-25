import Foundation
import NotepadCore

var failures = 0
func check(_ condition: Bool, _ name: String) {
    print("\(condition ? "ok  " : "FAIL") \(name)")
    if !condition { failures += 1 }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macnotepad-test-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: dir) }

// Session survives a restart, including unsaved and unicode text.
let store = try SessionStore(directory: dir)
var session = Session()
let a = TabState(name: "new 1", isDirty: true)
let b = TabState(name: "new 2")
session.tabs = [a, b]
session.selected = 1
try store.save(session, changed: [a.id: "héllo 👋\nline 2", b.id: "second"])
var loaded = try SessionStore(directory: dir).load()
check(loaded.session == session, "session restored")
check(loaded.texts[a.id] == "héllo 👋\nline 2" && loaded.texts[b.id] == "second", "tab text restored")

// Unchanged tabs keep their text; closed tabs stay closed.
session.tabs = [a]
session.selected = 0
try store.save(session, changed: [:])
loaded = store.load()
check(loaded.session.tabs == [a] && loaded.texts[a.id] == "héllo 👋\nline 2", "unchanged tab kept")
check(loaded.texts[b.id] == nil && loaded.session.tabs.count == 1, "closed tab stays closed")
let left = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)
check(left.count == 1, "closed tab backup removed")

// A damaged manifest must not lose text.
try Data("{broken".utf8).write(to: dir.appendingPathComponent("session.json"))
loaded = store.load()
check(loaded.session.tabs.count == 1 && loaded.texts[a.id] == "héllo 👋\nline 2", "recovers from damaged manifest")

// Files
let win = try TextFile.decode(Data("a\r\nb\r\n".utf8))
check(win.text == "a\nb\n" && win.lineEnding == .crlf && win.encoding == .utf8, "CRLF detected")
check(try TextFile.encode(win.text, encoding: win.encoding, lineEnding: win.lineEnding) == Data("a\r\nb\r\n".utf8), "CRLF round trip")
for encoding: TextEncoding in [.utf8, .utf8BOM, .utf16LE, .utf16BE] {
    let data = try TextFile.encode("né\n", encoding: encoding, lineEnding: .lf)
    let back = try TextFile.decode(data)
    check(back.text == "né\n" && back.encoding == encoding, "round trip \(encoding.label)")
}
check(try TextFile.decode(Data([0x63, 0x61, 0x66, 0xE9])).text == "café", "Windows-1252 fallback")
check((try? TextFile.decode(Data([1, 0, 2, 0, 0]))) == nil, "binary refused")
check((try? TextFile.encode("👋", encoding: .windows1252, lineEnding: .lf)) == nil, "unencodable reported")

// CSV
check(CSV.parse("a,b\n\"x,y\",\"say \"\"hi\"\"\"\n\"two\nlines\",z\n", delimiter: ",")
      == [["a", "b"], ["x,y", "say \"hi\""], ["two\nlines", "z"]], "quoted fields")
check(CSV.parse("a,b,\n", delimiter: ",") == [["a", "b", ""]], "trailing empty field")
check(CSV.detect("id,name\n1,ann\n2,bo\n") == ",", "comma detected")
check(CSV.detect("id;name\n1;ann\n2;bo\n") == ";", "semicolon detected")
check(CSV.detect("id\tname\n1\tann\n2\tbo") == "\t", "tab detected")
check(CSV.detect("Hello, world.\nThis is a note\nwith plain text.\n") == nil, "prose is not CSV")
check(CSV.detect("a,b\n", fileName: "x.csv") == ",", ".csv trusted")
check(CSV.detect("id,name\n" + String(repeating: "1,abcdefgh\n", count: 5000)) == ",", "large text detected")

print(failures == 0 ? "All checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
