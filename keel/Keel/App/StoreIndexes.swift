import Foundation
import SQLite3

/// Lookup indexes on Keel's own database files, so lists come back in order straight from the index.
///
/// Why: without them every sorted list ("newest mail first", "notes by last edit", "task by id") made SQLite read
/// every row, with full mail bodies and note pages, and sort it all in temporary files. Each time anything saved
/// (every sync step), every list on screen did that again: 1 GB of disk writes in a day (iOS diagnostics, build 277)
/// and the 1–4 second freezes in Slow moments. With an index SQLite walks the rows already in order and stops at the
/// limit; nothing is written.
///
/// This adds plain SQLite indexes only. Your data, Keel's data model and iCloud sync are untouched; SwiftData never
/// sees a difference except speed. If a future update rebuilds a table, the index is simply added again next launch.
enum StoreIndexes {
    /// Columns worth an index wherever they exist (Core Data names a property `receivedAt` column `ZRECEIVEDAT`).
    /// Sort keys of Keel's lists, and the ids it looks rows up by.
    private static let columns = [
        "ZID", "ZRECEIVEDAT", "ZPRIORITYSCORE", "ZUPDATEDAT", "ZCREATEDAT", "ZPARENTID", "ZNOTEID", "ZTASKID",
        "ZGOALID", "ZFOLDER", "ZDUEDATE", "ZCOMPLETEDAT", "ZDAY", "ZDATE", "ZSTARTEDAT", "ZSTARTDATE", "ZSTART",
        "ZTAKENAT", "ZSENTAT", "ZREMINDAT", "ZTHREADID", "ZACCOUNTID", "ZMESSAGEID", "ZTITLE", "ZNAME", "ZTRIAGEDAT", "ZEKREMINDERID",
    ]

    /// Runs off the main thread a few seconds after launch. Quick when the indexes are already there (one look at
    /// the file's table list); the first time, a large mailbox can take a few seconds, in the background.
    static func ensureSoon(_ urls: [URL]) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4) {
            for url in urls { ensure(url) }
        }
    }

    private static func ensure(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            sqlite3_close(db); return
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 3_000)

        // Core Data's entity tables: "Z" + name. Skip its bookkeeping (Z_PRIMARYKEY, Z_METADATA, Z_2TAGS joins…)
        // and iCloud's mirror tables (ANSCK…).
        let tables = strings(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name GLOB 'Z[A-Z]*'")
        let existing = Set(strings(db, "SELECT name FROM sqlite_master WHERE type = 'index'"))
        var todo: [String] = []
        for table in tables {
            let cols = Set(strings(db, "SELECT name FROM pragma_table_info('\(table)')"))
            for col in columns where cols.contains(col) {
                let name = "KEEL_\(table)_\(col)"
                if !existing.contains(name) { todo.append("CREATE INDEX IF NOT EXISTS \"\(name)\" ON \"\(table)\" (\"\(col)\")") }
            }
        }
        // One index per transaction, so Keel's own saves never wait more than one index's worth.
        for sql in todo {
            if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
                print("StoreIndexes:", String(cString: sqlite3_errmsg(db)))
                if sqlite3_errcode(db) == SQLITE_BUSY { return }     // in use right now; next launch finishes it
            }
        }
    }

    private static func strings(_ db: OpaquePointer, _ sql: String) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) { out.append(String(cString: c)) }
        }
        return out
    }
}
