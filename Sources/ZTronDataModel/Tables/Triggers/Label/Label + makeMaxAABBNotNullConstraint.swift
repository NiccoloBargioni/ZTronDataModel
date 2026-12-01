import Foundation
@preconcurrency import SQLite

extension Label {
    /// `label_not_null_constraints`: before an insert on `LABEL`, the max AABB attributes must either be all `NULL`,
    /// or all `NOT NULL` and in `[0, 1]`.
    func makeMaxAABBNotNullConstraint(for dbConnection: Connection) throws {
        let labelModel = DomainModel.label
        let originX = NEW[labelModel.maxAABBOriginXColumn]
        let originY = NEW[labelModel.maxAABBOriginYColumn]
        let width = NEW[labelModel.maxAABBWidthColumn]
        let height = NEW[labelModel.maxAABBHeightColumn]

        let allNull = originX == nil && originY == nil && width == nil && height == nil
        let allNotNull = originX != nil && originY != nil && width != nil && height != nil
        let originInRange = (0.0...1.0) ~= originX && (0.0...1.0) ~= originY
        let sizeInRange = (0.0...1.0) ~= width && (0.0...1.0) ~= height

        let createTriggerQuery = labelModel.table.createTrigger(
            "label_not_null_constraints",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                !(allNull || (allNotNull && originInRange && sizeInRange)),
                then: raise(
                    .abort,
                    "\(labelModel.maxAABBOriginXColumn.template),\(labelModel.maxAABBOriginYColumn.template), \(labelModel.maxAABBWidthColumn.template) and \(labelModel.maxAABBHeightColumn.template) must either be all NULL or all NOT NULL when inserting on table \(labelModel.tableName)"
                )
            ).end
        }

        try dbConnection.run(createTriggerQuery)
    }
}
