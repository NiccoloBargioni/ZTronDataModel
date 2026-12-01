import Foundation
@preconcurrency import SQLite

extension BoundingCircle {
    /// `bounding_circle_not_null_constraint`: before an insert on `BOUNDING_CIRCLE`, the normalized center coordinates
    /// must either be all `NULL`, or all `NOT NULL` and in `[0, 1]`.
    func makeNotNullTrigger(for dbConnection: Connection) throws {
        let boundingCircleModel = DomainModel.boundingCircle
        let centerX = NEW[boundingCircleModel.normalizedCenterXColumn]
        let centerY = NEW[boundingCircleModel.normalizedCenterYColumn]

        let allNull = centerX == nil && centerY == nil
        let allNotNull = centerX != nil && centerY != nil
        let allInRange = (0.0...1.0) ~= centerX && (0.0...1.0) ~= centerY

        let createTriggerQuery = boundingCircleModel.table.createTrigger(
            "bounding_circle_not_null_constraint",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                !(allNull || (allNotNull && allInRange)),
                then: raise(
                    .abort,
                    "\(boundingCircleModel.normalizedCenterXColumn.template) and \(boundingCircleModel.normalizedCenterYColumn.template) must either be all NULL or all NOT NULL when inserting on table \(boundingCircleModel.tableName)"
                )
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
