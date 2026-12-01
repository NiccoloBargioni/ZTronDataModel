import Foundation
import SQLite

/// - `MAP(name, position, assetsImageName, game)`
/// - `PK(name, game)`
/// - `FK(game) REFERENCES GAME(name) ON DELETE CASCADE ON UPDATE CASCADE`
public final class SerializedMapModel: ReadMapOptional, ObservableObject {
    private let name: String
    private let position: Int
    private let game: String
    
    internal init(
        name: String,
        position: Int,
        game: String
    ) {
        self.name = name
        self.position = position
        self.game = game
    }
    
    
    internal init(_ fromRow: Row, namespaceColumns: Bool = false) {
        let map = DBMS.map
        
        self.name = namespaceColumns ? fromRow[map.table[map.nameColumn]] :  fromRow[map.nameColumn]
        self.position = namespaceColumns ? fromRow[map.table[map.positionColumn]] : fromRow[map.positionColumn]
        self.game = namespaceColumns ? fromRow[map.table[map.foreignKeys.gameColumn]] : fromRow[map.foreignKeys.gameColumn]
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.name)
        hasher.combine(self.game)
    }
    
    public static func == (lhs: SerializedMapModel, rhs: SerializedMapModel) -> Bool {
        return lhs.name == rhs.name && lhs.game == rhs.game && lhs.position == rhs.position
    }
    
    public func getName() -> String {
        return self.name
    }
        
    public func getPosition() -> Int {
        return self.position
    }

    public func getGame() -> String {
        return self.game
    }
    
    public func toString() -> String {
        return """
        MAP(
            name: \(self.name),
            position: \(self.position),
            game: \(self.game)
        )
        """
    }
    
    public final func getMutableCopy() -> WritableDraft {
        return Self.WritableDraft(from: self)
    }
    
    public final class WritableDraft {
        private let owner: SerializedMapModel
        private var position: Int
        
        private var didPositionUpdate: Bool = false
        
        internal init(from: SerializedMapModel) {
            self.owner = from
            self.position = from.getPosition()
        }
        
        public final func getName() -> String {
            return self.owner.name
        }
        
        @discardableResult public final func withUpdatedPosition(_ newPosition: Int) -> WritableDraft {
            if self.position != newPosition {
                self.position = newPosition
                self.didPositionUpdate = true
            }
            return self
        }
        
        
        internal final func didPositionChange() -> Bool {
            return self.didPositionUpdate
        }
        
        public final func getPreviousPosition() -> Int {
            return self.owner.position
        }

        
        public final func getPosition() -> Int {
            return self.position
        }
        
                
        internal final func getImmutableCopy() -> SerializedMapModel {
            let owner = self.owner
            return SerializedMapModel(
                name: owner.getName(),
                position: self.position,
                game: owner.getGame()
            )
        }
    }

}
