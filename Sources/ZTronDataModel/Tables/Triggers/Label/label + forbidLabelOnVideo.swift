import Foundation
@preconcurrency import SQLite

extension Label {
    /// `forbid_label_on_video`: before an insert on `LABEL`, fails with `cannot attach a label to a video` when the
    /// visual media the new row references is not an `image`.
    ///
    /// A new row that references no visual media is left to the foreign key, which refuses it.
    ///
    /// - Note: Databases created before schema version 1 have a version of this trigger that fires on `OUTLINE`
    /// instead of `LABEL`, and looks at the type of an arbitrary labelled visual media instead of the one `NEW`
    /// references. `SchemaMigrator` replaces it.
    func forbidLabelOnVideo(for dbConnection: Connection) throws {
        let label = DomainModel.label
        let visualMedia = DomainModel.visualMedia
        let media = visualMedia.table

        let isNewImage = media[visualMedia.nameColumn] == NEW[label.foreignKeys.imageColumn] &&
            media[visualMedia.foreignKeys.galleryColumn] == NEW[label.foreignKeys.galleryColumn] &&
            media[visualMedia.foreignKeys.toolColumn] == NEW[label.foreignKeys.toolColumn] &&
            media[visualMedia.foreignKeys.tabColumn] == NEW[label.foreignKeys.tabColumn] &&
            media[visualMedia.foreignKeys.mapColumn] == NEW[label.foreignKeys.mapColumn] &&
            media[visualMedia.foreignKeys.gameColumn] == NEW[label.foreignKeys.gameColumn]

        let mediaTypeOfNewImage = media
            .select(media[visualMedia.typeColumn])
            .filter(isNewImage)
            .asScalarSubquery

        let createTriggerQuery = label.table.createTrigger(
            "forbid_label_on_video",
            ifNotExists: true,
            .before,
            .insert,
            when: mediaTypeOfNewImage != "image"
        ) {
            raise(.abort, "cannot attach a label to a video")
        }

        try dbConnection.run(createTriggerQuery)
    }
}
