import SQLiteKit
#if canImport(Darwin)
import Darwin
#elseif os(Linux)
import CPlatformPOSIX
#endif

#if !hasFeature(Embedded)
#error("This test must be compiled with Embedded Swift enabled")
#endif

private nonisolated(unsafe) var checks = 0

private func check(_ condition: Bool, _ message: String, line: UInt = #line) {
    checks += 1
    guard condition else {
        print("FAIL line \(line): \(message)")
        fflush(nil)
        fatalError("SQLiteKit test failed")
    }
}

private func expectError(_ message: String, _ body: () throws(SQLiteError) -> Void) {
    do {
        try body()
        check(false, message)
    } catch {
        switch error {
        case .error(let detail): check(!detail.isEmpty, message)
        }
    }
}

private struct Fragment: SQLQuery {
    let sql: String
}

private struct Record: RowMapper, Equatable {
    var fields: [SQLiteValue?] = []
    mutating func set(value: SQLiteValue?, at index: Int) {
        check(index == fields.count, "mapper receives ordered column indices")
        fields.append(value)
    }
}

private struct Select: QueryResultMapper {
    let query: String
    var parameters: [SQLParameter] = []
    var precompilation: Precompilation = .none
    func newRecord() -> Record { Record() }
}

private struct Effect: QueryMapper {
    let query: String
    var parameters: [SQLParameter] = []
    var precompilation: Precompilation = .none
}

@main struct Main {
    static func main() throws(SQLiteError) {
        try run("SQL query builders and value objects", testValues)
        try run("Schema declaration objects", testSchemaObjects)
        try run("Connection initialization and lifetime", testConnection)
        try run("Prepared statements and all SQLite storage classes", testPreparedStatements)
        try run("Named statement replacement, reset, and reuse", testPrecompiled)
        try run("QueryMapper and QueryResultMapper", testMappers)
        try run("Schema creation and every metadata API", testSchema)
        try run("Schema updates and flexible/strict modes", testMigration)
        try run("SQLite errors and recovery", testErrors)
        try run("SCUL identifiers", testScul)
        print("PASS: 10 test groups, \(checks) assertions")
    }

    private static func run(_ name: String, _ test: () throws(SQLiteError) -> Void) throws(SQLiteError) {
        let starting = checks
        do {
            try test()
        } catch {
            if case .error(let message) = error {
                print("FAIL: \(name): \(message)")
            }
            fflush(nil)
            throw error
        }
        print("PASS: \(name) (\(checks - starting) assertions)")
        fflush(nil)
    }

    private static func database() throws(SQLiteError) -> SQLiteDatabase {
        guard let db = try SQLiteDatabase(path: ":memory:") else { fatalError("open") }
        return db
    }

    private static func rows(_ db: SQLiteDatabase, _ sql: String) throws(SQLiteError) -> [[SQLiteValue?]] {
        guard let result = try db.result(parepared: PreparedStatement(query: sql)) else {
            fatalError("expected SQLResult")
        }
        check(result.header == nil, "header defaults to nil")
        return result.records
    }

    private static func testValues() throws(SQLiteError) {
        check("SELECT 1".sql == "SELECT 1", "String SQLQuery")
        check(["SELECT 1", "SELECT 2"].sql == "SELECT 1\nSELECT 2", "Array SQLQuery")
        check(sql("a", "b").sql == "ab", "default separator")
        check(sql(separator: ",", "a", "b", "c").sql == "a,b,c", "custom separator")
        check(sql().sql == "", "empty SQL")
        check(QueryBuilder.buildExpression(Fragment(sql: "SELECT 1")) == "SELECT 1", "custom SQLQuery")
        let built: BuiltSQLQuery = QueryBuilder.buildBlock("a", "b")
        check(built.sql == "a\nb", "QueryBuilder")
        check(QueryBuilder.buildBlock().isEmpty, "empty query builder")

        check(SQLiteSynchronous.off.rawValue == "OFF", "synchronous off")
        check(SQLiteSynchronous.normal.rawValue == "NORMAL", "synchronous normal")
        check(SQLiteSynchronous.full.rawValue == "FULL", "synchronous full")
        check(SQLiteTempStore.memory.rawValue == "MEMORY", "memory temp store")
        check(SQLiteTempStore.none.rawValue == "none", "default temp store")
        check(EntityType.table.rawValue == "table" && EntityType.view.rawValue == "view", "table/view raw values")
        check(EntityType.trigger.rawValue == "trigger" && EntityType.index.rawValue == "index", "trigger/index raw values")
        check(EntityType.other.rawValue == "", "other entity")
        check(Order.asc.rawValue == "ASC" && Order.desc.rawValue == "DESC", "sort order")

        let bytes: SQLiteBlob = [0, 255]
        check(SQLiteValue.blob(bytes).description == "[0, 255]", "blob description")
        check(SQLiteValue.integer(-7).description == "-7", "integer description")
        check(SQLiteValue.real(1.5).description == "1.5", "real description")
        check(SQLiteValue.text("مرحبا").description == "مرحبا", "text description")
        check(SQLiteValue.integer(7) != .real(7), "storage-class equality")
        let row = Row(entries: [("id", .integer(7)), ("name", .text("Aisha")), (nil, .blob(bytes)), ("null", nil)])
        check(row[0] == .integer(7) && row["id"] == .integer(7), "row by index and name")
        check(row[1] == .text("Aisha") && row["name"] == .text("Aisha"), "row text")
        check(row[2] == .blob(bytes), "unnamed field by index")
        check(row["null"] == nil && row["missing"] == nil && row[3] == nil, "null and missing fields")
        let singleton = Row(entries: [("name", .text("Aisha"))])
        check(singleton.description == "[name: Aisha]", "row description")
        check(Row(entries: []).description == "[]", "empty row description")
        let repeated = Row(entries: [("id", .integer(1)), ("id", .integer(2))])
        check(repeated["id"] == .integer(2) && repeated[0] == .integer(1), "duplicate name retains positional values")
        check(row[-1] == nil && row[4] == nil, "out-of-range row indices")
    }

    private static func testSchemaObjects() throws(SQLiteError) {
        let empty = Table(name: "sample")
        check(empty.name == "sample" && empty.columns.isEmpty && empty.primaryKey == nil, "empty table")
        check(empty.foreignKeys.isEmpty && empty.indices.isEmpty && empty.uniqueConstraints.isEmpty && empty.checks.isEmpty, "empty constraints")
        check("a".name == "a" && "a".sqlName == "[a]", "String NamedColumnProtocol")
        let ascending = OrderedColumn(name: "a")
        let descending = OrderedColumn(name: "b", order: .desc)
        check(ascending.name == "a" && ascending.order == .asc && ascending.sqlName == "[a] ASC", "ascending ordered column")
        check(descending.name == "b" && descending.order == .desc && descending.sqlName == "[b] DESC", "descending ordered column")
        let column: NamedColumn = "a"
        let ordered = NamedColumn(descending)
        check(column.name == "a" && column.sqlName == "[a]", "literal NamedColumn")
        check(ordered.name == "b" && ordered.sqlName == "[b] DESC", "generic NamedColumn")
        let plain = Column(name: "a", type: "INTEGER", notNull: true, defaultValue: "0")
        check(plain.name == "a" && plain.type == "INTEGER" && plain.description == "[a] INTEGER NOT NULL DEFAULT 0", "plain Column")
        let virtual = plain.generation(.virtual("b + 1"))
        let stored = Column(name: "c", type: "INTEGER").generation(.stored("a + b"))
        check(virtual.description == "[a] INTEGER NOT NULL DEFAULT 0 GENERATED ALWAYS AS (b + 1) VIRTUAL", "virtual ColumnGeneration")
        check(stored.description == "[c] INTEGER GENERATED ALWAYS AS (a + b) STORED", "stored ColumnGeneration")
        check(plain.description == "[a] INTEGER NOT NULL DEFAULT 0", "Column value semantics")
        let table = empty
            .column(name: "a", type: "INTEGER", notNull: true)
            .column(name: "b", type: "INTEGER")
            .column(name: "c", type: "INTEGER") { $0.generation(.virtual("a + b")) }
            .primaryKey(name: "pk", columns: ["a"])
            .foreignKey(name: "fk", columns: ["b"], references: "parent", on: ["id"])
            .unique(name: "uq", columns: ["b"])
            .index(name: "idx", columns: [column, ordered])
            .index(name: "idx_ordered", columns: [descending], unique: true)
            .check("a > 0")
            .check { "b > 0" }
        check(empty.columns.isEmpty && table.columns.count == 3, "Table value semantics and column modifier")
        let primary = table.primaryKey!
        check(primary.name == "pk" && primary.columns[0].name == "a", "PrimaryKey attributes")
        check(primary.description == "CONSTRAINT [pk] PRIMARY KEY ([a])", "PrimaryKey SQL")
        check(primary.order("DESC").order == ["DESC"] && primary.order.isEmpty, "PrimaryKey order metadata")
        let fk = table.foreignKeys[0]
        check(fk.name == "fk" && fk.columns == ["b"] && fk.reference == "parent" && fk.on == ["id"], "ForeignKey attributes")
        check(fk.description == "CONSTRAINT fk FOREIGN KEY ([b]) REFERENCES parent([id])", "ForeignKey SQL")
        let unique = table.uniqueConstraints[0]
        check(unique.name == "uq" && unique.columns[0].name == "b" && unique.description == "CONSTRAINT [uq] UNIQUE([b])", "UniqueConstraint")
        let index = table.indices[0]
        check(index.name == "idx" && index.table == "sample" && !index.unique && index.columns.count == 2, "Index attributes")
        check(index.description == "CREATE INDEX [idx] ON [sample]([a],[b] DESC)", "Index SQL")
        check(table.indices[1].description == "CREATE UNIQUE INDEX [idx_ordered] ON [sample]([b] DESC)", "generic Table.index")
        let standalone = Index(name: "standalone", table: "sample", columns: [descending])
        check(standalone.description == "CREATE INDEX [standalone] ON [sample]([b] DESC)", "generic Index initializer")
        check(table.checks == ["a > 0", "b > 0"], "both check overloads")
        check(Table.creationStatement(name: table.name, columns: table.columns, primaryKey: primary, foreignKeys: [fk], uniqueConstraints: [unique], checks: table.checks) ==
              "CREATE TABLE [sample]([a] INTEGER NOT NULL,[b] INTEGER,[c] INTEGER GENERATED ALWAYS AS (a + b) VIRTUAL,CONSTRAINT [pk] PRIMARY KEY ([a]),CONSTRAINT fk FOREIGN KEY ([b]) REFERENCES parent([id]),CONSTRAINT [uq] UNIQUE([b]),CHECK (a > 0),CHECK (b > 0));", "CREATE TABLE SQL")
        let view = View(name: "v") { "CREATE VIEW v AS"; Fragment(sql: "SELECT 1") }
        let trigger = Trigger(name: "t") { "CREATE TRIGGER t AFTER INSERT ON sample"; "BEGIN SELECT 1; END;" }
        check(view.name == "v" && view.sql == "CREATE VIEW v AS\nSELECT 1" && view.description == view.sql, "View")
        check(trigger.name == "t" && trigger.sql == "CREATE TRIGGER t AFTER INSERT ON sample\nBEGIN SELECT 1; END;" && trigger.description == trigger.sql, "Trigger")
        let declarations: [SchemaDeclaration] = SchemeBuilder.buildBlock(
            SchemeBuilder.buildExpression(table), SchemeBuilder.buildExpression(index),
            SchemeBuilder.buildExpression(view), SchemeBuilder.buildExpression(trigger))
        check(declarations.count == 4, "SchemeBuilder")
        if case .table(let item) = declarations[0] { check(item.name == "sample", "table entity") }
        else { check(false, "table entity") }
        if case .index(let item) = declarations[1] { check(item.name == "idx", "index entity") }
        else { check(false, "index entity") }
        if case .view(let item) = declarations[2] { check(item.name == "v", "view entity") }
        else { check(false, "view entity") }
        if case .trigger(let item) = declarations[3] { check(item.name == "t", "trigger entity") }
        else { check(false, "trigger entity") }
        check(SchemeBuilder.buildBlock().isEmpty, "empty SchemeBuilder")
    }

    private static func testConnection() throws(SQLiteError) {
        for (mode, expected) in [(SQLiteSynchronous.off, Int64(0)), (.normal, 1), (.full, 2)] {
            let db = try SQLiteDatabase(path: ":memory:", tempStore: .memory, synchronous: mode, cacheSize: 256, mmapSize: 0)!
            check(try rows(db, "PRAGMA synchronous") == [[.integer(expected)]], "synchronous pragma")
            check(try rows(db, "PRAGMA foreign_keys") == [[.integer(1)]], "foreign keys pragma")
            check(try rows(db, "PRAGMA temp_store") == [[.integer(2)]], "memory temp_store")
            check(try rows(db, "PRAGMA cache_size") == [[.integer(256)]], "cache_size pragma")
            db.close()
        }
        let db = try SQLiteDatabase(path: ":memory:", tempStore: .none)!
        check(try rows(db, "PRAGMA temp_store") == [[.integer(0)]], "default temp_store")
        db.close()
        db.close()
        expectError("closed database rejects queries") { () throws(SQLiteError) in _ = try db.result(parepared: PreparedStatement(query: "SELECT 1")) }
        expectError("closed database rejects execute") { () throws(SQLiteError) in try db.execute(query: "SELECT 1") }
        db.precompile(name: "closed", query: "SELECT 1")
        check(try db.result(precompiled: "closed", parameters: []) == nil, "closed database does not cache statements")

        var template = Array("/tmp/sqlitekit-tests-XXXXXX".utf8CString)
        let directory = template.withUnsafeMutableBufferPointer { buffer -> String in
            guard let bytes = buffer.baseAddress, let path = mkdtemp(bytes) else { fatalError("mkdtemp") }
            return String(cString: path)
        }
        let path = "\(directory)/persist.sqlite"
        defer {
            unlink(path)
            unlink(path + "-wal")
            unlink(path + "-shm")
            rmdir(directory)
        }
        let file = try SQLiteDatabase(path: path)!
        try file.execute(query: "CREATE TABLE persisted(value TEXT); INSERT INTO persisted VALUES ('saved');")
        check(try rows(file, "PRAGMA journal_mode") == [[.text("wal")]], "file database WAL")
        file.close()
        let reopened = try SQLiteDatabase(path: path)!
        check(try rows(reopened, "SELECT value FROM persisted") == [[.text("saved")]], "file persistence across reopen")
        reopened.close()
        expectError("database open error") { () throws(SQLiteError) in _ = try SQLiteDatabase(path: "/dev/null/invalid.sqlite") }
    }

    private static func testPreparedStatements() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        try db.execute(query: Fragment(sql: "CREATE TABLE test(id INTEGER PRIMARY KEY, label TEXT UNIQUE, payload BLOB, number REAL)"))
        var statement = PreparedStatement(query: "INSERT INTO test VALUES (?, ?, ?, ?)") { [.integer(9_000_000_000)] }
        statement.add(parameter: .text("مرحبا"))
        statement.add(parameter: .blob([0, 255]))
        statement.add(parameter: .real(-1.25))
        check(statement.query == "INSERT INTO test VALUES (?, ?, ?, ?)", "PreparedStatement query")
        let inserted = try db.result(parepared: statement)!
        check(inserted.affected == 1 && inserted.lastInsertRowId == 9_000_000_000 && inserted.records.isEmpty, "insert result metadata")
        let result = try db.result(header: true, parepared: PreparedStatement(
            query: "SELECT ?, id, label, payload, number, NULL FROM test", parameters: [.int(Int32.min)]))!
        check(result.header == ["?", "id", "label", "payload", "number", "NULL"], "column names")
        check(result.records == [[.integer(Int64(Int32.min)), .integer(9_000_000_000), .text("مرحبا"), .blob([0, 255]), .real(-1.25), nil]], "all storage classes")
        check(try rows(db, "SELECT NULL, X'', ''") == [[nil, .blob([]), .text("")]], "empty values distinct from NULL")
        let empty = try db.result(parepared: PreparedStatement(query: "SELECT ?, ?, ?", parameters: [.blob([]), .text(""), .integer(Int64.min)]))!
        check(empty.records == [[.blob([]), .text(""), .integer(Int64.min)]], "empty bindings and Int64 minimum")
        let nul = try db.result(parepared: PreparedStatement(query: "SELECT ?", parameters: [.text("A\0B")]))!
        check(nul.records == [[.text("A\0B")]], "embedded NUL text round trip")
        check(try rows(db, "SELECT * FROM test WHERE 0").isEmpty, "empty selection")
        try db.execute { "UPDATE test SET number=2.5;"; "UPDATE test SET label='changed';" }
        check(try rows(db, "SELECT label, number FROM test") == [[.text("changed"), .real(2.5)]], "builder execute")
    }

    private static func testPrecompiled() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        db.precompile(name: "one", query: Fragment(sql: "SELECT ? AS value"))
        let first = try db.result(header: true, precompiled: "one", parameters: [.integer(3)])!
        check(first.header == ["value"] && first.records == [[.integer(3)]], "direct precompile")
        let second = try db.result(precompiled: "one", parameters: [.text("two")])!
        check(second.header == nil && second.records == [[.text("two")]], "cached binding replacement")
        check(try db.result(precompiled: "one", parameters: [])?.records == [[nil]], "cached bindings cleared")
        expectError("cached excess bindings") { () throws(SQLiteError) in
            _ = try db.result(precompiled: "one", parameters: [.int(1), .int(2)])
        }
        check(try db.result(precompiled: "one", parameters: [])?.records == [[nil]], "cached bindings cleared after binding error")
        db.precompile(name: "one") { "SELECT 7" }
        check(try db.result(precompiled: "one", parameters: [])?.records == [[.integer(7)]], "named statement replacement")
        db.precompile(name: "invalid", query: "BAD SQL")
        check(try db.result(precompiled: "invalid", parameters: []) == nil, "failed precompilation not cached")
        check(try db.result(precompiled: "missing", parameters: []) == nil, "missing precompilation")
    }

    private static func testMappers() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        try db.execute(query: "CREATE TABLE records(id INTEGER PRIMARY KEY, value TEXT)")
        let insert = "INSERT INTO records VALUES (?, ?)"
        let single = try db.result(mapper: Effect(query: insert, parameters: [.integer(1), .text("a")]))
        check(single.affected == 1 && single.lastInsertRowId == 1, "uncached QueryMapper")
        for id in 2...3 {
            let effect = try db.result(mapper: Effect(query: insert, parameters: [.integer(Int64(id)), .text("b")], precompilation: .named("insert")))
            check(effect.affected == 1 && effect.lastInsertRowId == Int64(id), "cached QueryMapper")
        }
        let query = "SELECT id, value, NULL FROM records WHERE id >= ? ORDER BY id"
        let all = try db.result(mapper: Select(query: query, parameters: [.integer(1)]))
        check(all.values == [Record(fields: [.integer(1), .text("a"), nil]), Record(fields: [.integer(2), .text("b"), nil]), Record(fields: [.integer(3), .text("b"), nil])], "uncached QueryResultMapper")
        check(all.affected == 1 && all.lastInsertRowId == 3, "SQLResultSet metadata")
        let cached = try db.values(mapper: Select(query: query, parameters: [.integer(2)], precompilation: .named("select")))
        check(cached == Array(all.values.dropFirst()), "values mapper")
        let scalar = try db.scalar(mapper: Select(query: query, parameters: [.integer(3)], precompilation: .named("select")))
        check(scalar == all.values.last, "scalar mapper with cached bindings")
        check(try db.scalar(mapper: Select(query: query, parameters: [.integer(4)], precompilation: .named("select"))) == nil, "scalar returns nil for no rows")
        expectError("cached mapper bind error") { () throws(SQLiteError) in
            _ = try db.values(mapper: Select(query: query, parameters: [.int(1), .int(2)], precompilation: .named("select")))
        }
        check(try db.values(mapper: Select(query: query, precompilation: .named("select"))).isEmpty, "cached mapper clears parameters after binding error")
    }

    private static func testSchema() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        try db.schema {
            Table(name: "parent").column(name: "a", type: "INTEGER", notNull: true).column(name: "b", type: "TEXT", notNull: true).primaryKey(name: "pk", columns: ["b", "a"])
            Table(name: "child").column(name: "id", type: "INTEGER", notNull: true).column(name: "x", type: "TEXT", notNull: true).column(name: "y", type: "INTEGER", defaultValue: "2")
                .primaryKey(name: "child_pk", columns: ["id"]).foreignKey(name: "fk", columns: ["x", "y"], references: "parent", on: ["b", "a"])
                .unique(name: "unique_child", columns: ["y", "x"]).check("length(x || ')') > 0")
            Table(name: "audit").column(name: "message", type: "TEXT")
            Table(name: "empty")
            Index(name: "index_child", table: "child", columns: [OrderedColumn(name: "x", order: .desc)])
            View(name: "child_view") { "CREATE VIEW child_view AS SELECT id FROM child" }
            Trigger(name: "child_trigger") { "CREATE TRIGGER child_trigger AFTER INSERT ON child BEGIN INSERT INTO audit VALUES ('created'); END;" }
        }
        check(try db.exist(table: "parent"), "existing table")
        check(try !db.exist(table: "empty"), "empty table declaration and missing table")
        check(try !db.exist(table: "missing"), "empty table declaration and missing table")
        check(try db.exist(table: "child", column: "x"), "existing column")
        check(try !db.exist(table: "child", column: "missing"), "missing column")
        check(try !db.exist(table: "missing", column: "x"), "missing column")
        let columns = try db.columns(table: "child")
        check(columns.map { $0.name } == ["id", "x", "y"] && columns.map { $0.cid } == [0, 1, 2], "ColumnInfo listing names and ids")
        check(columns[0].type == "INTEGER" && columns[0].notNull && columns[0].defaultValue == nil, "ColumnInfo type and nullability")
        let info = try db.info(table: "child", column: "y")!
        check(info.cid == 2 && info.name == "y" && info.type == "INTEGER" && !info.notNull && info.defaultValue == "2", "ColumnInfo lookup")
        check(try db.info(table: "child", column: "missing") == nil, "missing metadata")
        check(try db.columns(table: "missing").isEmpty, "missing metadata")
        check(try db.primaryKey(table: "parent")?.columns == ["b", "a"], "PrimaryKeyInfo ordered columns")
        check(try db.primaryKey(table: "audit")?.columns == [], "no primary key")
        let fk = try db.foreignKeys(table: "child")[0]
        check(fk.id == 0 && fk.table == "parent" && fk.from == ["x", "y"] && fk.to == ["b", "a"], "ForeignKeyInfo mapping")
        check(fk.onUpdate == "NO ACTION" && fk.onDelete == "NO ACTION" && fk.match == "NONE", "ForeignKeyInfo actions")
        check(try db.info(table: "child", foreignKey: ["x", "y"], references: "parent", on: ["b", "a"])?.id == 0, "foreign key lookup")
        check(try db.info(table: "child", foreignKey: ["y"], references: "parent", on: ["a"]) == nil, "missing foreign key")
        check(try db.foreignKeys(table: "audit").isEmpty, "missing foreign key")
        let index = try db.info(table: "child", index: "index_child")!
        check(index.columns == ["x"] && !index.unique, "IndexInfo")
        check(try db.info(table: "child", index: "missing") == nil, "missing index")
        let unique = try db.uniqueConstraints(table: "child")
        check(unique.count == 1 && unique[0].columns == ["y", "x"] && unique[0].unique, "unique constraints")
        check(try db.uniqueColumns(table: "child") == Set([["y", "x"]]), "unique columns")
        check(try db.uniqueConstraints(table: "audit").isEmpty, "no unique constraints")
        check(try db.uniqueColumns(table: "audit").isEmpty, "no unique constraints")
        check(try db.checkExpressions(table: "child") == ["length(x || ')') > 0"], "check constraints")
        check(try db.checkExpressions(table: "audit").isEmpty, "check constraints")
        let view = try db.info(view: "child_view")!
        check(view.name == "child_view" && view.sql == "CREATE VIEW child_view AS SELECT id FROM child", "ViewInfo")
        let trigger = try db.info(trigger: "child_trigger")!
        check(trigger.name == "child_trigger" && trigger.sql == "CREATE TRIGGER child_trigger AFTER INSERT ON child BEGIN INSERT INTO audit VALUES ('created'); END", "TriggerInfo")
        check(try db.info(view: "missing") == nil, "missing view and trigger")
        check(try db.info(trigger: "missing") == nil, "missing view and trigger")
        let entities = try db.entities()
        check(entities.contains { $0.name == "child" && $0.type == .table && $0.sql != nil }, "EntityInfo")
        check(try db.entities(type: .table).count == 3, "table filter")
        check(try db.entities(type: .view).map { $0.name } == ["child_view"], "view filter")
        check(try db.entities(type: .trigger).map { $0.name } == ["child_trigger"], "trigger filter")
        check(try db.entities(type: .index).contains { $0.name == "index_child" }, "index filter")
        check(try db.entities(type: .other).isEmpty, "other filter")
        try db.execute { "INSERT INTO parent VALUES (2,'p');"; "INSERT INTO child VALUES (7,'p',2);" }
        check(try rows(db, "SELECT * FROM child_view") == [[.integer(7)]], "view executes")
        check(try rows(db, "SELECT * FROM audit") == [[.text("created")]], "trigger executes")
        expectError("enforced foreign key") { () throws(SQLiteError) in
            try db.execute(query: "INSERT INTO child VALUES (8,'missing',2)")
        }
        try db.execute(query: "CREATE TABLE [odd'name] ([odd'column] TEXT)")
        check(try db.exist(table: "odd'name", column: "odd'column"), "quoted identifiers in existence query")
        check(try db.info(table: "odd'name", column: "odd'column")?.name == "odd'column", "quoted identifiers in column metadata")
        check(try db.columns(table: "odd'name").count == 1, "quoted identifiers in listing")
        check(try db.checkExpressions(table: "odd'name").isEmpty, "quoted identifiers in check lookup")
    }

    private static func testMigration() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        try db.schema {
            Table(name: "items").column(name: "id", type: "INTEGER", notNull: true).column(name: "name", type: "TEXT").primaryKey(name: "pk", columns: ["id"]).unique(name: "uq", columns: ["name"])
        }
        try db.execute(query: "INSERT INTO items VALUES (1,'one')")
        try db.schema(mode: .flexible) {
            Table(name: "items").column(name: "id", type: "INTEGER", notNull: true).column(name: "name", type: "TEXT").column(name: "extra", type: "INTEGER", defaultValue: "5")
                .column(name: "name_length", type: "INTEGER") { $0.generation(.virtual("length(name)")) }.primaryKey(name: "pk", columns: ["id"])
        }
        check(try db.uniqueColumns(table: "items").contains(["name"]), "flexible preserves existing unique constraint")
        check(try rows(db, "SELECT * FROM items") == [[.integer(1), .text("one"), .integer(5), .integer(3)]], "additional and generated columns")
        try db.schema(mode: .strict) {
            Table(name: "items").column(name: "id", type: "INTEGER", notNull: true).column(name: "name", type: "TEXT").column(name: "extra", type: "INTEGER", defaultValue: "6")
                .column(name: "name_length", type: "INTEGER") { $0.generation(.stored("length(name)")) }.primaryKey(name: "pk", columns: ["id"]).check("extra > 0")
            View(name: "v") { "CREATE VIEW v AS SELECT id FROM items" }
        }
        check(try db.uniqueColumns(table: "items").isEmpty, "strict removes obsolete unique and adds check")
        check(try db.checkExpressions(table: "items") == ["extra > 0"], "strict removes obsolete unique and adds check")
        check(try rows(db, "SELECT * FROM items") == [[.integer(1), .text("one"), .integer(5), .integer(3)]], "migration preserves data")
        check(try db.info(table: "items", column: "extra")?.defaultValue == "6", "migration changes default")
        check(try db.info(table: "items", column: "name_length")?.hidden == 3, "migration changes generated storage to stored")
        try db.schema {
            View(name: "v") { "CREATE VIEW v AS SELECT name FROM items" }
        }
        check(try rows(db, "SELECT * FROM v") == [[.text("one")]], "view replaced")

        try db.schema {
            Table(name: "log").column(name: "message", type: "TEXT")
            Index(name: "item_index", table: "items", columns: ["id"])
            Trigger(name: "item_trigger") { "CREATE TRIGGER item_trigger AFTER INSERT ON items BEGIN INSERT INTO log VALUES ('old'); END;" }
        }
        try db.schema {
            Index(name: "item_index", table: "items", columns: ["name"], unique: true)
            Trigger(name: "item_trigger") { "CREATE TRIGGER item_trigger AFTER INSERT ON items BEGIN INSERT INTO log VALUES ('new'); END;" }
        }
        check(try db.info(table: "items", index: "item_index")?.unique == true, "index replaced with unique index")
        check(try db.info(table: "items", index: "item_index")?.columns == ["name"], "index changed columns")
        try db.execute(query: "INSERT INTO items(id,name,extra) VALUES (2,'two',2)")
        check(try rows(db, "SELECT * FROM log") == [[.text("new")]], "trigger replacement executes new SQL")
        expectError("invalid index replacement") { () throws(SQLiteError) in
            try db.schema {
                Index(name: "item_index", table: "items", columns: ["missing"])
            }
        }
        check(try db.info(table: "items", index: "item_index")?.columns == ["name"], "failed replacement preserves previous index")

        try db.schema {
            Table(name: "generated").column(name: "value", type: "INTEGER")
        }
        try db.execute(query: "INSERT INTO generated VALUES (4)")
        try db.schema {
            Table(name: "generated").column(name: "value", type: "INTEGER")
                .column(name: "twice", type: "INTEGER") { $0.generation(.stored("value * 2")) }
        }
        check(try rows(db, "SELECT * FROM generated") == [[.integer(4), .integer(8)]], "stored column added by rebuild")
        check(try db.info(table: "generated", column: "twice")?.hidden == 3, "stored generated flag")
        expectError("incompatible schema migration") { () throws(SQLiteError) in
            try db.schema {
                Table(name: "generated").column(name: "value", type: "INTEGER").check("value < 0")
                    .column(name: "twice", type: "INTEGER") { $0.generation(.stored("value * 2")) }
            }
        }
        check(try rows(db, "SELECT * FROM generated") == [[.integer(4), .integer(8)]], "failed rebuild preserves source data")
        check(try !db.exist(table: "_generated"), "failed rebuild removes temporary table")
        check(try rows(db, "PRAGMA foreign_keys") == [[.integer(1)]], "failed rebuild restores foreign keys")
        check(try db.checkExpressions(table: "generated").isEmpty, "failed rebuild preserves constraints")

        try db.schema {
            Table(name: "pk_remove").column(name: "value", type: "INTEGER").primaryKey(name: "pk", columns: ["value"])
        }
        try db.schema(mode: .strict) {
            Table(name: "pk_remove").column(name: "value", type: "INTEGER")
        }
        check(try db.primaryKey(table: "pk_remove")?.columns == [], "strict removes primary key")
        try db.schema {
            Table(name: "ref1").column(name: "id", type: "INTEGER").primaryKey(name: "p1", columns: ["id"])
            Table(name: "ref2").column(name: "id", type: "INTEGER").primaryKey(name: "p2", columns: ["id"])
            Table(name: "relation").column(name: "id", type: "INTEGER").foreignKey(name: "f", columns: ["id"], references: "ref1", on: ["id"])
        }
        try db.schema(mode: .flexible) {
            Table(name: "relation").column(name: "id", type: "INTEGER").foreignKey(name: "f", columns: ["id"], references: "ref1", on: ["id"])
        }
        check(try db.foreignKeys(table: "relation").first?.table == "ref1", "flexible matches existing foreign key")
        try db.schema(mode: .strict) {
            Table(name: "relation").column(name: "id", type: "INTEGER").foreignKey(name: "f", columns: ["id"], references: "ref2", on: ["id"])
        }
        check(try db.foreignKeys(table: "relation").first?.table == "ref2", "strict detects referenced table change")
    }

    private static func testErrors() throws(SQLiteError) {
        let db = try database()
        defer { db.close() }
        try db.execute(query: "CREATE TABLE test(id INTEGER PRIMARY KEY)")
        expectError("invalid execute") { () throws(SQLiteError) in try db.execute(query: "INSERT INTO missing VALUES (1)") }
        if case .error(let message) = db.lastError() { check(!message.isEmpty, "lastError message") }
        expectError("invalid schema creation") { () throws(SQLiteError) in
            try db.schema {
                Table(name: "broken").column(name: "id", type: "INTEGER").primaryKey(name: "bad", columns: ["missing"])
            }
        }
        check(try !db.exist(table: "broken"), "invalid schema did not create table")
        expectError("invalid prepare") { () throws(SQLiteError) in _ = try db.result(parepared: PreparedStatement(query: "BAD SQL")) }
        expectError("extra parameters") { () throws(SQLiteError) in _ = try db.result(parepared: PreparedStatement(query: "SELECT 1", parameters: [.int(1)])) }
        try db.execute(query: "INSERT INTO test VALUES (1)")
        expectError("prepared constraint failure") { () throws(SQLiteError) in _ = try db.result(parepared: PreparedStatement(query: "INSERT INTO test VALUES (1)")) }
        db.precompile(name: "insert") { "INSERT INTO test VALUES (?)" }
        expectError("cached constraint failure") { () throws(SQLiteError) in _ = try db.result(precompiled: "insert", parameters: [.integer(1)]) }
        check(try db.result(precompiled: "insert", parameters: [.integer(2)])?.affected == 1, "cached statement resets after error")
        expectError("side effect mapper failure") { () throws(SQLiteError) in _ = try db.result(mapper: Effect(query: "INSERT INTO test VALUES (2)")) }
        expectError("result mapper failure") { () throws(SQLiteError) in _ = try db.result(mapper: Select(query: "INSERT INTO test VALUES (2) RETURNING id")) }
        check(try rows(db, "SELECT id FROM test ORDER BY id") == [[.integer(1)], [.integer(2)]], "connection usable after errors")
    }

    private static func testScul() throws(SQLiteError) {
        let first = Scul()
        let second = Scul()
        var previous = first.generate()
        check(previous > 0, "positive SCUL")
        for _ in 0..<100 {
            let next = second.generate(resolve: .increment)
            check(next > previous, "increment monotonic across instances")
            previous = next
        }
        for _ in 0..<100 {
            let next = first.generate(resolve: .waiting)
            check(next > previous, "waiting monotonic across instances")
            previous = next
        }
    }
}
