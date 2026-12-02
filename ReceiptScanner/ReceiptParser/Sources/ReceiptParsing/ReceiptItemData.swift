//
//  ReceiptItemData.swift
//  ReceiptParsing
//
//  Created by Kun Niu on 2026-11-22.
//

import Foundation

public struct ReceiptItemData: Identifiable, Codable, Sendable {
    public var id: UUID
    public let itemNumber: String?
    public let name: String
    public var price: Double
    public var discount: Double?
    public var confidence: Float

    public init(id: UUID = UUID(), itemNumber: String?, name: String, price: Double, discount: Double? = nil, confidence: Float = 1.0) {
        self.id = id
        self.itemNumber = itemNumber
        self.name = name
        self.price = price
        self.discount = discount
        self.confidence = confidence
    }
}
