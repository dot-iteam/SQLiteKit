//
//  InfoExtension.swift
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
    /// Returns metadata for a column in a table.
    func info(table: String, column: String) throws(SQLiteError) -> ColumnInfo? {
        let sql = "SELECT cid, name, type, [notnull], dflt_value, hidden FROM pragma_table_xinfo(?) WHERE name = ?"
        guard let stmt = try bind(query: sql, parameters: [.text(table), .text(column)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return nil
        }
        let cid = getInt(statement: stmt, at: 0)
        let name = getString(statement: stmt, at: 1) ?? ""
        let type = getString(statement: stmt, at: 2) ?? ""
        let notNull = getInt(statement: stmt, at: 3) != 0
        let defaultValue = getString(statement: stmt, at: 4)
        return ColumnInfo(cid: Int(cid), name: name, type: type, notNull: notNull, defaultValue: defaultValue, hidden: getInt(statement: stmt, at: 5))
    }
    /// Returns primary key metadata for a table.
    ///
    /// - Important: The current implementation queries SQLite table metadata and
    ///   is intended to use the supplied table name.
    func primaryKey(table: String) throws(SQLiteError) -> PrimaryKeyInfo? {
        let sql = "SELECT name FROM pragma_table_info(?) WHERE pk > 0 ORDER BY pk"
        return PrimaryKeyInfo(columns: try stringColumn(query: sql, parameters: [.text(table)]))
    }
    /// Returns metadata for an index on a table.
    ///
    /// - Parameters:
    ///   - table: The table that owns the index.
    ///   - index: The index name.
    ///   - origin: SQLite's index origin filter, such as `c` for created indexes
    ///     or `u` for unique constraints.
    func info(table: String, index: String, origin: String = "c") throws(SQLiteError) -> IndexInfo? {
        let sql1 = "SELECT [unique] FROM pragma_index_list(?) WHERE origin = ? AND name = ?"
        guard let stmt1 = try bind(query: sql1, parameters: [.text(table), .text(origin), .text(index)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt1) }
        guard try step(stmt1) else {
            return nil
        }
        let unique = getInt(statement: stmt1, at: 0) != 0
        let sql = "SELECT name FROM pragma_index_xinfo(?) ORDER BY seqno"
        let columns = try stringColumn(query: sql, parameters: [.text(index)]).filter { !$0.isEmpty }
        return IndexInfo(columns: columns, unique: unique)
    }
    /// Returns metadata for a foreign key that matches the supplied relationship.
    func info(table: String, foreignKey: [String], references: String, on: [String]) throws(SQLiteError) -> ForeignKeyInfo? {
        try foreignKeys(table: table).first {
            $0.table == references && $0.from == foreignKey && $0.to == on
        }
    }
    /// Returns metadata for a view.
    func info(view: String) throws(SQLiteError) -> ViewInfo? {
        let sql = "SELECT name, sql FROM sqlite_schema WHERE type='view' AND name=?"
        guard let stmt = try bind(query: sql, parameters: [.text(view)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return nil
        }
        let name = getString(statement: stmt, at: 0) ?? ""
        let sqlString = getString(statement: stmt, at: 1) ?? ""
        return ViewInfo(name: name, sql: sqlString)
    }
    /// Returns metadata for a trigger.
    func info(trigger: String) throws(SQLiteError) -> TriggerInfo? {
        let sql = "SELECT name, sql FROM sqlite_schema WHERE type='trigger' AND name=?"
        guard let stmt = try bind(query: sql, parameters: [.text(trigger)]) else {
            throw lastError()
        }
        defer { sqlite3_finalize(stmt) }
        guard try step(stmt) else {
            return nil
        }
        let name = getString(statement: stmt, at: 0) ?? ""
        let sqlString = getString(statement: stmt, at: 1) ?? ""
        return TriggerInfo(name: name, sql: sqlString)
    }
}
