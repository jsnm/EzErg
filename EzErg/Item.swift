//
//  Item.swift
//  EzErg
//
//  Created by Jason Morrow on 2026-01-18.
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
