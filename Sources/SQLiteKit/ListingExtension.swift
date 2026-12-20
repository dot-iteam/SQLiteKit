//
//  ListingExtension.swift
//  SQLiteKit
//
//  Created by Dot iTeam on 2026-06-04.
//

#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
public extension SQLiteDatabase {
    /// Returns unique constraints declared on a table.
    func uniqueConstraints(table: String) throws(SQLiteError) -> [IndexInfo] {
        let sql = "SELECT name FROM pragma_index_list(?) WHERE origin = 'u'"
        let names = try stringColumn(query: sql, parameters: [.text(table)])
        let _indices: [IndexInfo?] = names.map {
            try? info(table: table, index: $0, origin: "u")
        }
        var indices: [IndexInfo] = []
        _indices.forEach {
            if let index = $0 {
                indices.append(index)
            }
        }
        return indices
    }
    /// Returns the column groups that participate in unique constraints.
    func uniqueColumns(table: String) throws(SQLiteError) -> Set<[String]> {
        let _set: [[String]] = try uniqueConstraints(table: table).map { item in item.columns }
        return Set<[String]>(_set)
    }
    /// Returns `CHECK` constraint expressions declared on a table.
    func checkExpressions(table: String) throws(SQLiteError) -> [String] {
        let sql = "SELECT sql FROM sqlite_schema WHERE type='table' AND name=?"
        guard let stmt = try bind(query: sql, parameters: [.text(table)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return []
        }
        let sqlString = getString(statement: stmt, at: 0) ?? ""
        return extractCheckConstraints(from: sqlString).sorted()
    }
    /// Lists SQLite schema entities.
    ///
    /// - Parameter type: Optional entity type filter.
    /// - Returns: Schema entries from `sqlite_schema`.
    func entities(type: EntityType? = nil) throws(SQLiteError) -> [EntityInfo] {
        let sql = sql("SELECT name, type, sql from sqlite_schema", type != nil ? " WHERE type='\(type!.rawValue)'" : "", ";")
        guard let stmt = prepareRaw(query: sql.sql) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        var result: [EntityInfo] = []
        while try step(stmt) {
            result.append(
EntityInfo(
                name: getString(statement: stmt, at: 0) ?? "",
                type: EntityType(
                    rawValue: getString(statement: stmt, at: 1) ?? ""
                ) ?? EntityType.other,
                sql: getString(statement: stmt, at: 2)
                )
)
        }
        return result
    }
    /// Lists columns declared on a table.
    func columns(table: String) throws(SQLiteError) -> [ColumnInfo] {
        let sql = "SELECT cid, name, type, [notnull], dflt_value, hidden FROM pragma_table_xinfo(?)"
        guard let stmt = try bind(query: sql, parameters: [.text(table)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        var result: [ColumnInfo] = []
        while try step(stmt) {
            let cid = getInt(statement: stmt, at: 0)
            let name = getString(statement: stmt, at: 1) ?? ""
            let type = getString(statement: stmt, at: 2) ?? ""
            let notNull = getInt(statement: stmt, at: 3) != 0
            let defaultValue = getString(statement: stmt, at: 4)
            result.append(ColumnInfo(cid: cid, name: name, type: type, notNull: notNull, defaultValue: defaultValue, hidden: getInt(statement: stmt, at: 5)))
        }
        return result
    }
    /// Lists foreign keys declared on a table.
    func foreignKeys(table: String) throws(SQLiteError) -> [ForeignKeyInfo] {
        let sql = "SELECT id, [table], [from], [to], on_update, on_delete, [match] FROM pragma_foreign_key_list(?) ORDER BY id, seq"
        guard let stmt = try bind(query: sql, parameters: [.text(table)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        var result: [ForeignKeyInfo] = []
        var current: ForeignKeyInfo?
        while try step(stmt) {
            let id = getInt(statement: stmt, at: 0)
            if current?.id != id {
                if let current { result.append(current) }
                current = ForeignKeyInfo(
                    id: id,
                    table: getString(statement: stmt, at: 1) ?? "",
                    from: [],
                    to: [],
                    onUpdate: getString(statement: stmt, at: 4) ?? "",
                    onDelete: getString(statement: stmt, at: 5) ?? "",
                    match: getString(statement: stmt, at: 6) ?? ""
                )
            }
            if let from = getString(statement: stmt, at: 2) {
                current?.from.append(from)
            }
            if let to = getString(statement: stmt, at: 3) {
                current?.to.append(to)
            }
        }
        if let current { result.append(current) }
        return result
    }
}

extension SQLiteDatabase {
    func stringColumn(query: String, parameters: [SQLParameter]) throws(SQLiteError) -> [String] {
        guard let stmt = try bind(query: query, parameters: parameters) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        var values: [String] = []
        while try step(stmt) {
            if let value = getString(statement: stmt, at: 0) {
                values.append(value)
            }
        }
        return values
    }
}
