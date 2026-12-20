//
//  Info.swift
//  SQLiteKit
//
//  Created by Dot iTeam on 2026-06-01.
//

/// Information about a column reported by SQLite table introspection.
public struct ColumnInfo: Sendable {
    public let cid: Int
    public let name: String
    public let type: String
    public let notNull: Bool
    public let defaultValue: String?
    /// SQLite hidden-column flag: 0 ordinary, 2 virtual generated, 3 stored generated.
    public let hidden: Int
}
/// Information about a table primary key reported by SQLite introspection.
public struct PrimaryKeyInfo: Sendable {
    public let columns: [String]
}
/// Information about a foreign key reported by SQLite introspection.
public struct ForeignKeyInfo: Sendable {
    public let id: Int
    public let table: String
    public internal(set) var from: [String]
    public internal(set) var to: [String]
    public let onUpdate: String
    public let onDelete: String
    public let match: String
}
/// Information about an index reported by SQLite introspection.
public struct IndexInfo: Sendable {
    public let columns: [String]
    public let unique: Bool
}
/// Information about a view reported by SQLite introspection.
public struct ViewInfo: Sendable {
    public let name: String
    public let sql: String
}
/// Information about a trigger reported by SQLite introspection.
public struct TriggerInfo: Sendable {
    public let name: String
    public let sql: String
}
/// Information about a SQLite schema entry.
public struct EntityInfo: Sendable {
    /// The schema entity name.
    public let name: String
    /// The schema entity type.
    public let type: EntityType
    /// The SQL statement SQLite stores for the entity, when available.
    public let sql: String?
}
