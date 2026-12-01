import Foundation
import SQLite

/// - `GALLERY(name, position, assetsImageName, tool, tab, map, game)`
public final class SerializedGalleryModel: ReadGalleryOptional {
    private let name: String
    private let position: Int
    private let assetsImageName: String?
    private let tool: String
    private let tab: String
    private let map: String
    private let game: String
    
    
    internal init(
        name: String,
        position: Int,
        assetsImageName: String?,
        tool: String,
        tab: String,
        map: String,
        game: String
    ) {
        self.name = name
        self.position = position
        self.assetsImageName = assetsImageName
        self.tool = tool
        self.tab = tab
        self.map = map
        self.game = game
    }
    
    internal init(_ fromRow: Row, namespaceColumns: Bool = false) {
        let gallery = DBMS.gallery
        
        self.name = namespaceColumns ? fromRow[gallery.table[gallery.nameColumn]] :  fromRow[gallery.nameColumn]
        self.position = namespaceColumns ? fromRow[gallery.table[gallery.positionColumn]] : fromRow[gallery.positionColumn]
        self.assetsImageName = namespaceColumns ? fromRow[gallery.table[gallery.assetsImageNameColumn]] : fromRow[gallery.assetsImageNameColumn]
        self.tool = namespaceColumns ? fromRow[gallery.table[gallery.foreignKeys.toolColumn]] : fromRow[gallery.foreignKeys.toolColumn]
        self.tab = namespaceColumns ? fromRow[gallery.table[gallery.foreignKeys.tabColumn]] : fromRow[gallery.foreignKeys.tabColumn]
        self.map = namespaceColumns ? fromRow[gallery.table[gallery.foreignKeys.mapColumn]] : fromRow[gallery.foreignKeys.mapColumn]
        self.game = namespaceColumns ? fromRow[gallery.table[gallery.foreignKeys.gameColumn]] : fromRow[gallery.foreignKeys.gameColumn]
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.name)
        hasher.combine(self.tool)
    }
    
    public static func == (lhs: SerializedGalleryModel, rhs: SerializedGalleryModel) -> Bool {
        return lhs.name == rhs.name && lhs.tool == rhs.tool &&
        lhs.tab == rhs.tab && lhs.map == rhs.map && lhs.game == rhs.game && lhs.position == rhs.position && lhs.assetsImageName == rhs.assetsImageName
    }
    
    public func getName() -> String {
        return self.name
    }
        
    public func getPosition() -> Int {
        return self.position
    }
    
    public func getAssetsImageName() -> String? {
        return self.assetsImageName
    }
        
    public func getTool() -> String {
        return self.tool
    }
    
    public func getTab() -> String {
        return self.tab
    }
    
    public func getMap() -> String {
        return self.map
    }
    
    public func getGame() -> String {
        return self.game
    }
    
    public func getMutableCopy() -> SerializedGalleryModel.WritableDraft {
        return .init(self)
    }
    
    public final class WritableDraft {
        private var name: String
        private var position: Int
        private var assetsImageName: String?
        
        private var didNameChange: Bool = false
        private var didPositionChange: Bool = false
        private var didAssetsImageNameChange: Bool = false
        
        private let owner: SerializedGalleryModel
        
        fileprivate init(_ parent: SerializedGalleryModel) {
            self.name = parent.name
            self.position = parent.position
            self.assetsImageName = parent.assetsImageName
            self.owner = parent
        }
        
        @discardableResult public final func withName(_ name: String) -> Self {
            if self.name != name.lowercased() {
                self.name = name.lowercased()
                self.didNameChange = true
            }
            return self
        }
        
        internal final func didNameUpdate() -> Bool {
            return self.didNameChange
        }
        
        public final func getName() -> String {
            return self.name
        }
        
        public final func getPreviousName() -> String {
            return self.owner.getName()
        }
        
        @discardableResult public final func withPosition(_ position: Int) -> Self {
            if self.position != position {
                self.position = position
                self.didPositionChange = true
            }
            return self
        }
        
        internal final func didPositionUpdate() -> Bool {
            return self.didPositionChange
        }
        
        public final func getPosition() -> Int {
            return self.position
        }
        
        public final func getPreviousPosition() -> Int {
            return self.owner.position
        }
        
        @discardableResult public final func withAssetsImageName(_ assetsImageName: String?) -> Self {
            if self.assetsImageName != assetsImageName {
                self.assetsImageName = assetsImageName
                self.didAssetsImageNameChange = true
            }
            return self
        }
        
        
        public final func didAssetsImageNameUpdate() -> Bool {
            return self.didAssetsImageNameChange
        }
        
        public final func getAssetsImageName() -> String? {
            return self.assetsImageName
        }

        public final func getPreviousAssetsImageName() -> String? {
            return self.owner.assetsImageName
        }
                
        public final func getTool() -> String {
            return self.owner.tool
        }
        
        public final func getTab() -> String {
            return self.owner.tab
        }
        
        public final func getMap() -> String {
            return self.owner.map
        }
        
        public final func getGame() -> String {
            return self.owner.game
        }
        
        internal final func getImmutableCopy() -> SerializedGalleryModel {
            let owner = self.owner
            
            return SerializedGalleryModel(
                name: self.name,
                position: self.position,
                assetsImageName: self.assetsImageName,
                tool: owner.tool,
                tab: owner.tab,
                map: owner.map,
                game: owner.game
            )
        }
    }
}
