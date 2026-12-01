import Foundation
@preconcurrency import SQLite

extension ScalarQuery where V: Value {
    /// The query as an operand of another expression: a scalar subquery, `(SELECT …)`.
    ///
    /// SQLite evaluates it to the value of the first row the query returns, or to `NULL` when it returns no row,
    /// hence the optional type.
    var asScalarSubquery: SQLite.Expression<V?> {
        return SQLite.Expression<V?>("(\(self.expression.template))", self.expression.bindings)
    }
}
