import Foundation

public final class AnySerializedVisualMediaModel: SerializedVisualMediaModel {
    public typealias WD = AnyWritableDraft
    
    private let base: any SerializedVisualMediaModel
    private let name: String?
    private let description: String?
    private let position: Int?
    private let searchLabel: String?
    /// `true` if `searchLabel` replaces the base's, even when it's `nil` (a draft cleared it).
    private let overridesSearchLabel: Bool
    
    
    internal init(
        _ base: any SerializedVisualMediaModel
    ) {
        self.base = base
        self.name = nil
        self.description = nil
        self.position = nil
        self.searchLabel = nil
        self.overridesSearchLabel = false
    }
    
    private init(
        base: any SerializedVisualMediaModel,
        name: String,
        description: String,
        position: Int,
        searchLabel: String?
    ) {
        self.base = base
        self.name = name.lowercased()
        self.description = description.lowercased()
        self.position = position
        self.searchLabel = searchLabel?.lowercased()
        self.overridesSearchLabel = true
    }
    
    public func getName() -> String {
        return self.name ?? base.getName()
    }
    
    public func getDescription() -> String {
        return self.description ?? base.getDescription()
    }
    
    public func getPosition() -> Int {
        return self.position ?? base.getPosition()
    }
    
    public func getSearchLabel() -> String? {
        return self.overridesSearchLabel ? self.searchLabel : base.getSearchLabel()
    }
    
    public func getGallery() -> String {
        return base.getGallery()
    }
    
    public func getTool() -> String {
        return base.getTool()
    }
    
    public func getTab() -> String {
        return base.getTab()
    }
    
    public func getMap() -> String {
        return base.getMap()
    }
    
    public func getGame() -> String {
        return base.getGame()
    }
    
    public func getType() -> VisualMediaType {
        return base.getType()
    }
    
    public func toString() -> String {
        return base.toString()
    }

    
    public static func == (lhs: AnySerializedVisualMediaModel, rhs: AnySerializedVisualMediaModel) -> Bool {
        return lhs.getName() == rhs.getName() && lhs.getGame() == rhs.getGame() && lhs.getMap() == rhs.getMap() && lhs.getTab() == rhs.getTab() && lhs.getTool() == rhs.getTool()
    }

    /// Hashes a subset of what `==` compares, through the same getters, so that equal values hash equally.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.getName())
        hasher.combine(self.getMap())
    }
    
    public final func getMutableCopy() -> AnySerializedVisualMediaModel.AnyWritableDraft {
        return .init(fromParent: self)
    }
 
    public final class AnyWritableDraft: SerializedVisualMediaModelWritableDraft {
        public func getPreviousDescription() -> String {
            return self.owner.getDescription()
        }
        
        public func getPreviousPosition() -> Int {
            return self.owner.getPosition()
        }
        
        public func getPreviousSearchLabel() -> String? {
            return self.owner.getSearchLabel()
        }
        
        
        public func getImmutableCopy() -> AnySerializedVisualMediaModel {
            let owner = self.owner
            return AnySerializedVisualMediaModel(
                base: owner,
                name: self.name,
                description: self.description,
                position: self.position,
                searchLabel: self.searchLabel
            )
        }
        
        public typealias M = AnySerializedVisualMediaModel
        private var name: String
        private var description: String
        private var position: Int
        private var searchLabel: String?
        private let owner: AnySerializedVisualMediaModel

        private init(
            name: String,
            description: String,
            position: Int,
            searchLabel: String? = nil,
            owner: AnySerializedVisualMediaModel
        ) {
            self.name = name
            self.description = description
            self.position = position
            self.searchLabel = searchLabel
            self.owner = owner
        }
        
        internal convenience init(fromParent: AnySerializedVisualMediaModel) {
            self.init(
                name: fromParent.getName(),
                description: fromParent.getDescription(),
                position: fromParent.getPosition(),
                searchLabel: fromParent.getSearchLabel(),
                owner: fromParent
            )
        }
        
        public func withName(_ name: String) -> Self {
            self.name = name.lowercased()
            return self
        }
        
        public func getPreviousName() -> String {
            return self.owner.getName()
        }

        
        public func withDescription(_ description: String) -> Self {
            self.description = description.lowercased()
            return self
        }
        
        public func withPosition(_ position: Int) -> Self {
            self.position = position
            return self
        }
        
        public func withSearchLabel(_ searchLabel: String?) -> Self {
            self.searchLabel = searchLabel?.lowercased()
            return self
        }
        
        public func getName() -> String {
            return self.name
        }
        
        public func getDescription() -> String {
            return self.description
        }
        
        public func getPosition() -> Int {
            return self.position
        }
        
        public func getSearchLabel() -> String? {
            return self.searchLabel
        }
        
        public func getGallery() -> String {
            return self.owner.getGallery()
        }
        
        public func getTool() -> String {
            return self.owner.getTool()
        }
        
        public func getTab() -> String {
            return self.owner.getTab()
        }
        
        public func getMap() -> String {
            return self.owner.getMap()
        }
        
        public func getGame() -> String {
            return self.owner.getGame()
        }
    }
}

