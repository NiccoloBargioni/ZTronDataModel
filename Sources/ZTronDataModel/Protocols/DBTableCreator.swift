import Foundation
import SQLite

protocol DBTableCreator: Sendable {
    func makeTable(for dbConnection: Connection) throws
    var table: SQLite.Table { get }
    var tableName: String { get }
}
