import Foundation
@preconcurrency import SQLite

extension VisualMedia {
    /// `forbid_empty_extension_for_video`: before an insert on `VISUAL_MEDIA`, a video must have an extension and an image
    /// must not have one.
    func forbidEmptyExtensionForVideo(for dbConnection: Connection) throws {
        let visualMedia = DomainModel.visualMedia
        let type = NEW[visualMedia.typeColumn]
        let fileExtension = NEW[visualMedia.extensionColumn]

        let isVideoWithoutExtension = type == "video" && fileExtension == nil
        let isImageWithExtension = type == "image" && fileExtension != nil

        let createTriggerQuery = visualMedia.table.createTrigger(
            "forbid_empty_extension_for_video",
            ifNotExists: true,
            .before,
            .insert,
            when: isVideoWithoutExtension || isImageWithExtension
        ) {
            raise(.abort, "videos must have nonempty extension, image must not provide an extension.")
        }

        try dbConnection.run(createTriggerQuery)
    }
}
