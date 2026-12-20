//
//  Help.swift
//  SQLiteKit
//
//  Created by Dot iTeam on 2026-06-02.
//

extension String {
    var trimmedSQLWhitespace: String {
        let characters = drop(while: { $0.isWhitespace })
        return String(characters.reversed().drop(while: { $0.isWhitespace }).reversed())
    }
}

func extractCheckConstraints(from sql: String) -> [String] {
    let characters = Array(sql)
    var results: [String] = []
    var index = 0

    // Move past quoted identifiers, string literals and SQL comments.
    func skipQuotedOrCommented() -> Bool {
        let current = characters[index]
        let next = index + 1 < characters.count ? characters[index + 1] : nil
        if current == "'" || current == "\"" || current == "`" || current == "[" {
            let end: Character = current == "[" ? "]" : current
            index += 1
            while index < characters.count {
                if characters[index] == end {
                    index += 1
                    if end == "]" || index == characters.count || characters[index] != end {
                        break
                    }
                }
                index += 1
            }
            return true
        }
        if current == "-", next == "-" {
            index += 2
            while index < characters.count && !characters[index].isNewline {
                index += 1
            }
            return true
        }
        if current == "/", next == "*" {
            index += 2
            while index + 1 < characters.count {
                if characters[index] == "*", characters[index + 1] == "/" {
                    index += 2
                    return true
                }
                index += 1
            }
            index = characters.count
            return true
        }
        return false
    }

    func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
    }

    while index < characters.count {
        if skipQuotedOrCommented() { continue }
        let start = index
        while index < characters.count && isIdentifierCharacter(characters[index]) {
            index += 1
        }
        guard start != index else {
            index += 1
            continue
        }
        guard String(characters[start..<index]).lowercased() == "check" else { continue }

        while index < characters.count && characters[index].isWhitespace {
            index += 1
        }
        guard index < characters.count, characters[index] == "(" else { continue }
        index += 1
        let expressionStart = index
        var depth = 1
        while index < characters.count {
            if skipQuotedOrCommented() { continue }
            if characters[index] == "(" {
                depth += 1
            } else if characters[index] == ")" {
                depth -= 1
                if depth == 0 { break }
            }
            index += 1
        }
        results.append(String(characters[expressionStart..<index]).trimmedSQLWhitespace)
        if index < characters.count { index += 1 }
    }
    return results
}
