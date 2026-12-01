import Foundation
@preconcurrency import SQLite

extension ImageVariant {
    /// `image_variant_bounding_frame_nullity_validation`: before an insert on `IMAGE_VARIANT`, the bounding frame attributes
    /// must either be all `NULL`, or all `NOT NULL` with width and height in `[0, 1]`.
    func makeBoundingFrameNullityCheckTrigger(for dbConnection: Connection) throws {
        let imageVariant = DomainModel.imageVariant
        let originX = NEW[imageVariant.boundingFrameOriginXColumn]
        let originY = NEW[imageVariant.boundingFrameOriginYColumn]
        let width = NEW[imageVariant.boundingFrameWidthColumn]
        let height = NEW[imageVariant.boundingFrameHeightColumn]

        let allNull = originX == nil && originY == nil && width == nil && height == nil
        let allNotNull = originX != nil && originY != nil && width != nil && height != nil
        let sizeInRange = (0.0...1.0) ~= width && (0.0...1.0) ~= height

        let triggerQuery = imageVariant.table.createTrigger(
            "image_variant_bounding_frame_nullity_validation",
            ifNotExists: true,
            .before,
            .insert
        ) {
            caseWhen(
                !(allNull || (allNotNull && sizeInRange)),
                then: raise(
                    .abort,
                    "bounding frame attributes must be either all NULL or all NOT NULL when inserting on table \(imageVariant.tableName)"
                )
            ).end
        }

        try dbConnection.run(triggerQuery)
    }
}
