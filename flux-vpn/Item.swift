//
//  Item.swift
//  flux-vpn
//
//  Created by AllenFlux on 2026/12/31.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
