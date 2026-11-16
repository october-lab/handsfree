//
//  Item.swift
//  handsfree
//
//  Created by Divya Prakash Jha on 16/11/26.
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
