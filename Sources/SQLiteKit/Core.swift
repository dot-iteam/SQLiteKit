// The Swift Programming Language
// https://docs.swift.org/swift-book

#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
fileprivate nonisolated(unsafe) let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
/// An error reported by SQLiteKit or the underlying SQLite connection.
public enum SQLiteError: Error {
    /// A SQLite error message.
    case error(String)
}
/// A SQL statement with positional parameters ready to bind.
public struct PreparedStatement : Sendable {
    /// The SQL text to prepare.
    public let query: String
    var parameters: [SQLParameter]
    /// Creates a prepared statement description.
    ///
    /// - Parameters:
    ///   - query: SQL text containing positional `?` placeholders.
    ///   - parameters: Values to bind in placeholder order.
    public init(query: String, parameters: [SQLParameter] = []) {
        self.query = query
        self.parameters = parameters
    }
    /// Creates a prepared statement description from a parameter builder closure.
    public init(query: String, parameters: () -> [SQLParameter]) {
        self.init(query: query, parameters: parameters())
    }
    /// Appends a value to the statement's positional parameter list.
    public mutating func add(parameter: SQLParameter) {
        parameters.append(parameter)
    }
}

#if hasFeature(Embedded)
/// A synchronous SQLite connection for Embedded Swift. Access it from a single
/// execution context, or serialize calls externally.
public final class SQLiteDatabase {
    var db: OpaquePointer?
    let synchronous: SQLiteSynchronous
    var precompiled: [String: OpaquePointer] = [:]
    /// Opens a SQLite database and applies SQLiteKit's startup pragmas.
    ///
    /// The initializer enables foreign keys, sets WAL journal mode, applies the
    /// requested synchronous mode, and optionally configures cache and memory map
    /// sizes.
    ///
    /// - Parameters:
    ///   - path: Filesystem path for the SQLite database. Use `":memory:"` for
    ///     an in-memory database.
    ///   - tempStore: Temporary storage preference.
    ///   - synchronous: SQLite synchronous write mode.
    ///   - cacheSize: Optional SQLite cache size pragma value.
    ///   - mmapSize: Optional SQLite memory map size pragma value.
    public init?(path: String, tempStore: SQLiteTempStore = .memory, synchronous: SQLiteSynchronous = .normal, cacheSize: Int? = nil, mmapSize: Int? = nil) throws(SQLiteError) {
        guard let db = try openDatabase(path: path, tempStore: tempStore, synchronous: synchronous, cacheSize: cacheSize, mmapSize: mmapSize) else {
            return nil
        }
        self.db = db
        self.synchronous = synchronous
    }
}
#else
/// An actor-isolated SQLite connection.
///
/// `SQLiteDatabase` serializes access to a SQLite database handle, configures
/// common pragmas during initialization, executes SQL, binds parameters, manages
/// reusable prepared statements, and inspects or synchronizes schema objects.
public actor SQLiteDatabase {
    var db: OpaquePointer?
    let synchronous: SQLiteSynchronous
    var precompiled: [String: OpaquePointer] = [:]
    /// Opens a SQLite database and applies SQLiteKit's startup pragmas.
    ///
    /// The initializer enables foreign keys, sets WAL journal mode, applies the
    /// requested synchronous mode, and optionally configures cache and memory map
    /// sizes.
    ///
    /// - Parameters:
    ///   - path: Filesystem path for the SQLite database. Use `":memory:"` for
    ///     an in-memory database.
    ///   - tempStore: Temporary storage preference.
    ///   - synchronous: SQLite synchronous write mode.
    ///   - cacheSize: Optional SQLite cache size pragma value.
    ///   - mmapSize: Optional SQLite memory map size pragma value.
    public init?(path: String, tempStore: SQLiteTempStore = .memory, synchronous: SQLiteSynchronous = .normal, cacheSize: Int? = nil, mmapSize: Int? = nil) throws(SQLiteError) {
        guard let db = try openDatabase(path: path, tempStore: tempStore, synchronous: synchronous, cacheSize: cacheSize, mmapSize: mmapSize) else {
            return nil
        }
        self.db = db
        self.synchronous = synchronous
    }
}
#endif

private func openDatabase(path: String, tempStore: SQLiteTempStore, synchronous: SQLiteSynchronous, cacheSize: Int?, mmapSize: Int?) throws(SQLiteError) -> OpaquePointer? {
    var _db: OpaquePointer?
    if sqlite3_open(path, &_db) != SQLITE_OK {
        let message = String(cString: sqlite3_errmsg(_db))
        sqlite3_close(_db)
        throw SQLiteError.error(message)
    }
    guard let _db else { return nil }
    var pragmaStatements = [
        "PRAGMA foreign_keys = ON;",
        "PRAGMA journal_mode = WAL;",
        "PRAGMA synchronous = \(synchronous.rawValue);"
    ]
    if let mmapSize {
        pragmaStatements.append("PRAGMA mmap_size = \(mmapSize);")
    }
    if let cacheSize {
        pragmaStatements.append("PRAGMA cache_size = \(cacheSize);")
    }
    if case .memory = tempStore {
        pragmaStatements.append("PRAGMA temp_store = \(tempStore.rawValue);")
    }
    do {
        try executeSQL(db: _db, query: pragmaStatements.sql)
    } catch {
        sqlite3_close(_db)
        throw error
    }
    return _db
}

extension SQLiteDatabase {
    /// Prepares and stores a named statement for later reuse.
    ///
    /// The statement can be executed with ``result(header:precompiled:parameters:)``.
    public func precompile(name: String, query: some SQLQuery) {
        guard let stmt = prepareRaw(query: query.sql) else { return }
        if let previous = precompiled.updateValue(stmt, forKey: name) {
            sqlite3_finalize(previous)
        }
    }
    /// Builds, prepares, and stores a named statement for later reuse.
    public func precompile(name: String, @QueryBuilder query: @Sendable () -> BuiltSQLQuery) {
        precompile(name: name, query: query())
    }
    func prepareRaw(query: String) -> OpaquePointer? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        return stmt
    }
    /// Creates or synchronizes schema entities with the database.
    ///
    /// Tables are created when missing. When SQLiteKit detects a supported table
    /// shape change, it creates a replacement table, copies data from the old
    /// table, drops the old table, and renames the replacement. Views, triggers,
    /// and indexes are dropped and recreated when their stored definition differs
    /// from the requested definition.
    ///
    /// - Parameters:
    ///   - mode: Comparison mode used when checking existing constraints.
    ///   - entities: Schema entities to create or synchronize.
    public func schema(mode: SchemaMatchMode = .strict, @SchemeBuilder entities: @Sendable () -> [SchemaDeclaration]) throws(SQLiteError) {
        print("Starting SQLite Schema Building...")
        var indices: [Index] = []
        for declaration in entities() {
            #if hasFeature(Embedded)
            let entity = declaration
            #else
            let entity: SQLiteSchemaEntity
            switch declaration {
            case let table as Table: entity = .table(table)
            case let index as Index: entity = .index(index)
            case let view as View: entity = .view(view)
            case let trigger as Trigger: entity = .trigger(trigger)
            default: continue
            }
            #endif
            switch entity {
            case .table(let table):
                indices.append(contentsOf: table.indices)
                guard table.columns.count > 0 else { continue }
                if !(try exist(table: table.name)) {
                    print("Creating table: \(table.name)")
                    try execute {
                        Table
                            .creationStatement(
                                name: table.name,
                                columns: table.columns,
                                primaryKey: table.primaryKey,
                                foreignKeys: table.foreignKeys,
                                uniqueConstraints: table.uniqueConstraints,
                                checks: table.checks
                            )
                    }
                } else {
                    var foundChange: Bool = false
                    if mode == .strict || table.primaryKey != nil {
                        let expected = table.primaryKey?.columns.map { $0.name } ?? []
                        let actual = try primaryKey(table: table.name)?.columns ?? []
                        if expected != actual {
                            foundChange = true
                            print("Found change in primary key of table: \(table.name)")
                        }
                    }
                    for column in table.columns {
                        if !(try exist(table: table.name, column: column.name)) {
                            if case .stored = column.generation {
                                foundChange = true
                            } else {
                                try execute {
                                    "ALTER TABLE \(table.name) ADD COLUMN"
                                    column.description
                                }
                                print("Found additional column of table: \(table.name) column: \(column.name)")
                            }
                        } else {
                            guard let info = try? info(table: table.name, column: column.name) else {
                                continue
                            }
                            let expectedHidden: Int
                            switch column.generation {
                            case .virtual: expectedHidden = 2
                            case .stored: expectedHidden = 3
                            case nil: expectedHidden = 0
                            }
                            if info.type != column.type || info.notNull != column.isNotNull || info.defaultValue != column.defaultValue || info.hidden != expectedHidden {
                                foundChange = true
                            }
                        }
                    }
                    if case .strict = mode {
                        var unmatched = try foreignKeys(table: table.name)
                        for foreignKey in table.foreignKeys {
                            if let index = unmatched.firstIndex(where: {
                                $0.table == foreignKey.reference
                                    && $0.from == foreignKey.columns
                                    && $0.to == foreignKey.on
                            }) {
                                unmatched.remove(at: index)
                            } else {
                                foundChange = true
                            }
                        }
                        if !unmatched.isEmpty {
                            foundChange = true
                            print("Found change in foreign keys of table: \(table.name)")
                        }
                    } else {
                        for foreignKey in table.foreignKeys {
                            let info = try info(
                                table: table.name,
                                foreignKey: foreignKey.columns,
                                references: foreignKey.reference,
                                on: foreignKey.on
                            )
                            if foreignKey.columns != info?.from || foreignKey.on != info?.to {
                                foundChange = true
                                print("Found change in foreign key of table: \(table.name) columns: \(foreignKey.columns) references: \(foreignKey.reference) on: \(foreignKey.on)")
                            }
                        }
                    }
                    if case .strict = mode {
                        let uniqueColumns = try uniqueColumns(table: table.name)
                        let currentUniqueSet = uniqueColumns.sorted(by: { $0.lexicographicallyPrecedes($1) })
                        let newUniqueSet = table.uniqueConstraints.map { $0.columns.map { $0.name } }.sorted(by: { $0.lexicographicallyPrecedes($1) })
                        if newUniqueSet != currentUniqueSet {
                            foundChange = true
                            print("Found change in unique constraints of table: \(table.name)")
                        }
                    } else {
                        let uniqueColumns = try uniqueColumns(table: table.name)
                        for uniqueConstraint in table.uniqueConstraints {
                            if !uniqueColumns.contains(uniqueConstraint.columns.map { $0.name }) {
                                foundChange = true
                                print(
                                    "Found change in unique constraint of table: \(table.name) columns: \(uniqueConstraint.columns)"
                                )
                            }
                        }
                    }
                    let orignalChecks = table.checks.map { $0.trimmedSQLWhitespace }.sorted()
                    let currentChecks = try checkExpressions(table: table.name).map{ $0.trimmedSQLWhitespace }.sorted()
                    if orignalChecks != currentChecks {
                        foundChange = true
                        print("Found change in check constraint of table: \(table.name)")
                    }
                    if foundChange {
                        var backupName = "_\(table.name)"
                        var tries = 0
                        while true {
                            do {
                                let backupExist = try exist(table: backupName)
                                if backupExist {
                                    backupName = "_\(backupName)"
                                    if tries < 64 {
                                        tries += 1
                                        continue
                                    } else {
                                        break
                                    }
                                } else {
                                    break
                                }
                            } catch {
                                break
                            }
                        }
                        print("Changing table: \(table.name) temporary backup: \(backupName)")
                        try rebuild(table: table, backupName: backupName)
                    }
                }
            case .index(let index):
                indices.append(index)
            case .view(let view):
                let info = try info(view: view.name)
                if info?.sql != view.sql {
                    print("Creating/Modifying view: \(view.name)")
                    try replaceSchemaObject(drop: "DROP VIEW IF EXISTS [\(view.name)];", create: view.sql)
                }
            case .trigger(let trigger):
                let info = try info(trigger: trigger.name)
                if info?.sql != trigger.sql {
                    print("Creating/Modifying trigger: \(trigger.name)")
                    try replaceSchemaObject(drop: "DROP TRIGGER IF EXISTS [\(trigger.name)];", create: trigger.sql)
                }
            }
        }
        for index in indices {
            let info = try info(table: index.table, index: index.name)
            if info?.columns != index.columns.map({ $0.name }) || info?.unique != index.unique {
                print("Creating/Modifying index: \(index.name)")
                try replaceSchemaObject(drop: "DROP INDEX IF EXISTS [\(index.name)];", create: index.description)
            }
        }
    }
    private func replaceSchemaObject(drop: String, create: String) throws(SQLiteError) {
        try execute(query: "SAVEPOINT sqlitekit_replace_schema;")
        do {
            try execute(query: drop)
            try execute(query: create)
            try execute(query: "RELEASE sqlitekit_replace_schema;")
        } catch {
            try? execute(query: "ROLLBACK TO sqlitekit_replace_schema; RELEASE sqlitekit_replace_schema;")
            throw error
        }
    }

    private func rebuild(table: Table, backupName: String) throws(SQLiteError) {
        guard let db, sqlite3_get_autocommit(db) != 0 else {
            throw SQLiteError.error("Schema rebuild requires an open connection outside a transaction")
        }
        let foreignKeysEnabled = try pragmaValue("foreign_keys") != 0
        let legacyAlterEnabled = try pragmaValue("legacy_alter_table") != 0
        try execute(query: "PRAGMA foreign_keys = OFF;")
        defer {
            try? execute(query: "PRAGMA foreign_keys = \(foreignKeysEnabled ? "ON" : "OFF");")
            try? execute(query: "PRAGMA legacy_alter_table = \(legacyAlterEnabled ? "ON" : "OFF");")
        }
        try execute(query: "BEGIN;")
        do {
            try execute {
                "PRAGMA legacy_alter_table = ON;"
                Table.creationStatement(name: backupName, columns: table.columns, primaryKey: table.primaryKey, foreignKeys: table.foreignKeys, uniqueConstraints: table.uniqueConstraints, checks: table.checks)
                "INSERT INTO [\(backupName)] (\(table.columns.filter { $0.generation == nil }.map { "[\($0.name)]" }.joined(separator: ",")))"
                "SELECT \(table.columns.filter { $0.generation == nil }.map { "[\($0.name)]" }.joined(separator: ","))"
                "FROM [\(table.name)];"
                "DROP TABLE [\(table.name)];"
                "ALTER TABLE [\(backupName)] RENAME TO [\(table.name)];"
                "COMMIT;"
            }
        } catch {
            try? execute(query: "ROLLBACK;")
            throw error
        }
    }

    private func pragmaValue(_ name: String) throws(SQLiteError) -> Int {
        guard let statement = prepareRaw(query: "PRAGMA \(name)") else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        guard try step(statement) else { throw lastError() }
        return getInt(statement: statement, at: 0)
    }

    func getHeader(for statement: OpaquePointer) -> [String] {
        let count = sqlite3_column_count(statement)
        var result: [String] = []
        for i in 0..<count {
            let name = String(cString: sqlite3_column_name(statement, Int32(i)))
            result.append(name)
        }
        return result
    }
    func bind(statement stmt: OpaquePointer, parameters: [SQLParameter]) throws(SQLiteError) {
        var index: Int32 = 1
        for parameter in parameters {
            let status: Int32
            switch parameter {
            case .int(let value):
                status = sqlite3_bind_int(stmt, index, value)
            case .text(let value):
                status = value.withCString { bytes in
                    sqlite3_bind_text64(stmt, index, bytes, UInt64(value.utf8.count),
                                        SQLITE_TRANSIENT_DESTRUCTOR, UInt8(SQLITE_UTF8))
                }
            case .blob(let value):
                status = value.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                    if buffer.isEmpty {
                        return sqlite3_bind_zeroblob(stmt, index, 0)
                    }
                    if buffer.count <= Int32.max {
                        return sqlite3_bind_blob(stmt, index, buffer.baseAddress,
                                                 Int32(buffer.count), SQLITE_TRANSIENT_DESTRUCTOR)
                    }
                    return sqlite3_bind_blob64(stmt, index, buffer.baseAddress,
                                               UInt64(buffer.count), SQLITE_TRANSIENT_DESTRUCTOR)
                }
            case .integer(let value):
                status = sqlite3_bind_int64(stmt, index, value)
            case .real(let value):
                status = sqlite3_bind_double(stmt, index, value)
            }
            guard status == SQLITE_OK else { throw lastError() }
            index += 1
        }
    }

    func step(_ statement: OpaquePointer?) throws(SQLiteError) -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw lastError()
        }
    }

    func bind(query: String, parameters: [SQLParameter]) throws(SQLiteError) -> OpaquePointer? {
        guard let stmt = prepareRaw(query: query) else {
            throw lastError()
        }
        do {
            try bind(statement: stmt, parameters: parameters)
            return stmt
        } catch {
            sqlite3_finalize(stmt)
            throw error
        }
    }
    func bind(prepared statement: PreparedStatement) throws(SQLiteError) -> OpaquePointer? {
        return try bind(query: statement.query, parameters: statement.parameters)
    }
    /// Executes a prepared statement description and returns tabular results.
    ///
    /// - Parameters:
    ///   - header: Pass `true` to include column names in the result.
    ///   - statement: Statement text and parameters to bind.
    /// - Returns: The result rows and effect metadata, or `nil` if the statement
    ///   could not be prepared.
    public func result(header: Bool = false, parepared statement: PreparedStatement) throws(SQLiteError) -> SQLResult? {
        guard let stmt = try bind(prepared: statement) else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        let header = header ? getHeader(for: stmt) : nil
        var result: [[SQLiteValue?]] = []
        while try step(stmt) {
            let row = getRow(statement: stmt)
            result.append(row)
        }
        return SQLResult(header: header, records: result, affected: sqlite3_changes64(db), lastInsertRowId: sqlite3_last_insert_rowid(db))
    }
    /// Executes a previously precompiled statement by name.
    ///
    /// - Parameters:
    ///   - header: Pass `true` to include column names in the result.
    ///   - name: Name supplied to ``precompile(name:query:)``.
    ///   - parameters: Values to bind in placeholder order.
    /// - Returns: The result rows and effect metadata, or `nil` when no statement
    ///   exists for `name`.
    public func result(header: Bool = false, precompiled name: String, parameters: [SQLParameter]) throws(SQLiteError) -> SQLResult? {
        guard let stmt = self.precompiled[name] else {
            return nil
        }
        defer {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        try bind(statement: stmt, parameters: parameters)
        let header = header ? getHeader(for: stmt) : nil
        var result: [[SQLiteValue?]] = []
        while try step(stmt) {
            let row = getRow(statement: stmt)
            result.append(row)
        }
        return SQLResult(
            header: header,
            records: result,
            affected: sqlite3_changes64(db),
            lastInsertRowId: sqlite3_last_insert_rowid(db)
        )
    }
    func getInt(statement: OpaquePointer?, at: Int32) -> Int {
        Int(sqlite3_column_int(statement, at))
    }
    func getString(statement: OpaquePointer?, at: Int32) -> String? {
        let cString = sqlite3_column_text(statement, at)
        guard let cString else { return nil }
        let count = Int(sqlite3_column_bytes(statement, at))
        return String(decoding: UnsafeBufferPointer(start: cString, count: count), as: UTF8.self)
    }
    func getReal(statement: OpaquePointer?, at: Int32) -> Double {
        sqlite3_column_double(statement, at)
    }
    func getBlob(statement: OpaquePointer?, at: Int32) -> SQLiteBlob? {
        let length = Int(sqlite3_column_bytes(statement, at))
        guard let bytes = sqlite3_column_blob(statement, at) else {
            return sqlite3_column_type(statement, at) == SQLITE_BLOB ? SQLiteBlob() : nil
        }
        #if hasFeature(Embedded)
        return Array(UnsafeRawBufferPointer(start: bytes, count: length))
        #else
        return SQLiteBlob(bytes: bytes, count: length)
        #endif
    }
    func getInteger(statement: OpaquePointer?, at: Int32) -> Int64 {
        sqlite3_column_int64(statement, at)
    }
    func getRow(statement: OpaquePointer?) -> [SQLiteValue?] {
        let count = sqlite3_column_count(statement)
        var entries: [SQLiteValue?] = []
        for i in 0..<count {
            let type = sqlite3_column_type(statement, i)
            switch type {
            case SQLITE_TEXT:
                #if hasFeature(Embedded)
                entries.append(getString(statement: statement, at: i).map(SQLiteValue.text))
                #else
                entries.append(getString(statement: statement, at: i))
                #endif
            case SQLITE_INTEGER:
                #if hasFeature(Embedded)
                entries.append(.integer(getInteger(statement: statement, at: i)))
                #else
                entries.append(getInteger(statement: statement, at: i))
                #endif
            case SQLITE_FLOAT:
                #if hasFeature(Embedded)
                entries.append(.real(getReal(statement: statement, at: i)))
                #else
                entries.append(getReal(statement: statement, at: i))
                #endif
            case SQLITE_BLOB:
                #if hasFeature(Embedded)
                entries.append(getBlob(statement: statement, at: i).map(SQLiteValue.blob))
                #else
                entries.append(getBlob(statement: statement, at: i))
                #endif
            default:
                entries.append(nil)
            }
        }
        return entries
    }
    private func mapperStatement<Mapper: QueryMapper>(_ mapper: Mapper) throws(SQLiteError) -> (OpaquePointer?, Bool) {
        switch mapper.precompilation {
        case .named(let name):
            if let statement = precompiled[name] {
                do {
                    try bind(statement: statement, parameters: mapper.parameters)
                } catch {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    throw error
                }
                return (statement, true)
            }
            let statement = try bind(query: mapper.query, parameters: mapper.parameters)
            precompiled[name] = statement
            return (statement, true)
        case .none:
            return (try bind(query: mapper.query, parameters: mapper.parameters), false)
        }
    }

    /// Executes a result mapper and converts rows into custom values.
    ///
    /// The mapper supplies SQL text, parameters, precompilation behavior, and a
    /// fresh record for every returned row.
    public func result<Mapper: QueryResultMapper>(mapper: Mapper) throws(SQLiteError) -> SQLResultSet<Mapper.Result> {
        let (statement, reuse) = try mapperStatement(mapper)
        defer {
            if reuse {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
            } else {
                sqlite3_finalize(statement)
            }
        }
        var result: [Mapper.Result] = []
        while try step(statement) {
            let row = getRow(statement: statement)
            var record = mapper.newRecord()
            var index = 0
            row.forEach { item in
                record.set(value: item, at: index)
                index += 1
            }
            result.append(record)
        }
        return SQLResultSet(
            values: result,
            affected: sqlite3_changes64(db),
            lastInsertRowId: sqlite3_last_insert_rowid(db)
        )
    }
    /// Executes a result mapper and returns only mapped values.
    public func values<Mapper: QueryResultMapper>(mapper: Mapper) throws(SQLiteError) -> [Mapper.Result] {
        try result(mapper: mapper).values
    }
    /// Executes a result mapper and returns the first mapped value.
    public func scalar<Mapper: QueryResultMapper>(mapper: Mapper) throws(SQLiteError) -> Mapper.Result? {
        try result(mapper: mapper).values.first
    }
    /// Executes a mapper for a statement that is expected to produce side effects.
    public func result<Mapper: QueryMapper>(mapper: Mapper) throws(SQLiteError) -> SQLEffect {
        let (statement, reuse) = try mapperStatement(mapper)
        defer {
            if reuse {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
            } else {
                sqlite3_finalize(statement)
            }
        }
        while try step(statement) {}
        return SQLEffect(
            affected: sqlite3_changes64(db),
            lastInsertRowId: sqlite3_last_insert_rowid(db)
        )
    }
    /// Returns whether a table exists.
    public func exist(table: String) throws(SQLiteError) -> Bool {
        let sql = "SELECT COUNT(*) FROM sqlite_schema WHERE type='table' AND name=?"
        guard let stmt = try bind(query: sql, parameters: [.text(table)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return false
        }
        let count = sqlite3_column_int(stmt, 0)
        return count > 0
    }
    /// Returns whether a column exists in a table.
    public func exist(table: String, column: String) throws(SQLiteError) -> Bool {
        let sql = "SELECT COUNT(*) FROM pragma_table_xinfo(?) WHERE name=?"
        guard let stmt = try bind(query: sql, parameters: [.text(table), .text(column)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return false
        }
        let count = sqlite3_column_int(stmt, 0)
        return count > 0
    }
    /// Executes SQL without returning rows.
    public func execute(query: some SQLQuery) throws(SQLiteError) {
        guard let db else { throw SQLiteError.error("Database is closed") }
        try executeSQL(db: db, query: query.sql)
    }
    /// Builds and executes SQL without returning rows.
    public func execute(@QueryBuilder query: () -> BuiltSQLQuery) throws(SQLiteError) {
        try execute(query: query())
    }
    /// Returns the last error message reported by the SQLite connection.
    public func lastError() -> SQLiteError {
        guard let db else { return .error("Database is closed") }
        let message = sqlite3_errmsg(db).flatMap { String(cString: $0) } ?? "Unknown SQLite error"
        return .error(message)
    }
    /// Finalizes precompiled statements and closes the SQLite connection.
    public func close() {
        guard let db else { return }
        for stmt in precompiled.values {
            sqlite3_finalize(stmt)
        }
        precompiled.removeAll()
        sqlite3_close(db)
        self.db = nil
    }
}


private func executeSQL(db: OpaquePointer, query: String) throws(SQLiteError) {
    var errorMessage: UnsafeMutablePointer<Int8>?
    if sqlite3_exec(db, query, nil, nil, &errorMessage) != SQLITE_OK {
        let message = errorMessage.map { String(cString: $0) } ?? "Unknown Error"
        sqlite3_free(errorMessage)
        throw SQLiteError.error(message)
    }
}
