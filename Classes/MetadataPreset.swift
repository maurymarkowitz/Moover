//
//  MetadataPreset.swift
//  Moover
//
//  Created by Damiano Galassi on 21/08/2017.
//

import Foundation
import MP42Foundation

@objc(SBMetadataPreset) final class MetadataPreset: NSObject, Preset {

    var pathExtension: String {
        return "sbpreset2"
    }
    @objc var title: String
    let metadata: MP42Metadata
    var replaceArtworks: Bool
    var replaceAnnotations: Bool

    let version: Int
    var changed: Bool

    convenience init(title: String) {
        self.init(title: title, metadata: MP42Metadata(), replaceArtworks: true, replaceAnnotations: true)
    }

    init(title: String, metadata: MP42Metadata, replaceArtworks: Bool, replaceAnnotations: Bool) {
        self.title = title
        self.metadata = metadata.copy() as! MP42Metadata
        Self.removeSourceIdentity(from: self.metadata)
        self.replaceArtworks = replaceArtworks
        self.replaceAnnotations = replaceAnnotations
        self.changed = true
        self.version = 2
    }

    // File identity and importer snapshots must not be stamped onto another file.
    private static func removeSourceIdentity(from metadata: MP42Metadata) {
        let excluded = Set(["ORIGINAL_HASH", "MKV_TAGS", "MKV_TAGS_EBML", "QT_MOOV_META", "QT_UDTA_META", "QT_UDTA_ITEMS", "RELEASE_PROVENANCE", "RELEASE_SCHEMA_VERSION"])
        metadata.freeformItems = metadata.freeformItems.filter {
            $0.namespaceName != "com.moover" || !excluded.contains($0.name ?? "")
        }
    }

    /// Both editor and queue use the same replace/keep semantics, including custom fields.
    func apply(to target: MP42Metadata) {
        let incoming = metadata.copy() as! MP42Metadata
        Self.removeSourceIdentity(from: incoming)
        let originalHashes = target.freeformItems.filter { $0.namespaceName == "com.moover" && $0.name == "ORIGINAL_HASH" }
        if replaceAnnotations {
            target.removeItems(target.items.filter { $0.identifier != MP42MetadataKeyCoverArt })
            target.removeAllQuickTimeSourceMetadata()
            target.removeAllFreeformMetadata()
        }
        if replaceArtworks {
            target.removeItems(target.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCoverArt))
        }
        for item in incoming.items { target.addItem(item.copy() as! MP42MetadataItem) }
        let keys = incoming.freeformItems
        target.freeformItems = target.freeformItems.filter { existing in
            !keys.contains { $0.namespaceName == existing.namespaceName && $0.name == existing.name }
        } + keys
        if !originalHashes.isEmpty {
            target.freeformItems = target.freeformItems.filter { $0.namespaceName != "com.moover" || $0.name != "ORIGINAL_HASH" } + originalHashes
        }
    }

    // MARK: NSCoding

    func encode(with aCoder: NSCoder) {
        aCoder.encode(title, forKey: "title")
        aCoder.encode(metadata, forKey: "metadata")
        aCoder.encode(version, forKey: "version")
        aCoder.encode(replaceArtworks, forKey: "replaceArtworks")
        aCoder.encode(replaceAnnotations, forKey: "replaceAnnotations")
    }

    required init?(coder aDecoder: NSCoder) {
        guard let title = aDecoder.decodeObject(of: NSString.self, forKey: "title") as String?,
            let metadata = aDecoder.decodeObject(of: MP42Metadata.self, forKey: "metadata") as MP42Metadata?
            else { return nil }

        let version = aDecoder.decodeInteger(forKey: "version")
        let replaceArtworks = aDecoder.decodeBool(forKey: "replaceArtworks")
        let replaceAnnotations = aDecoder.decodeBool(forKey: "replaceAnnotations")

        self.title = title
        self.metadata = metadata
        self.replaceArtworks = replaceArtworks
        self.replaceAnnotations = replaceAnnotations
        self.version = version
        self.changed = false
    }

    static var supportsSecureCoding: Bool { return true }

    // MARK: NSCopying

    func copy(with zone: NSZone? = nil) -> Any {
        return MetadataPreset(title: title, metadata: metadata, replaceArtworks: replaceArtworks, replaceAnnotations: replaceAnnotations)
    }
}
