import AppKit
import StorageCore
import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        func ns(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
    }
    static let free = Color(light: 0xE4E6E9, dark: 0x3F434A)
}

extension Verdict {
    /// Três cores validadas entre si para daltonismo, mais um cinza neutro.
    var color: Color {
        switch self {
        case .regenerable: Color(light: 0x00B894, dark: 0x00A888)
        case .review: Color(light: 0xF47230, dark: 0xE76624)
        case .yours: Color(light: 0x257DE0, dark: 0x338CED)
        case .system: Color(light: 0x6B7179, dark: 0x565B63)
        }
    }
    var ink: Color { self == .regenerable || self == .review ? Color(light: 0x0B0B0B, dark: 0x0B0B0B) : .white }
    var label: String {
        switch self {
        case .regenerable: "Volta sozinho"
        case .review: "Vale revisar"
        case .yours: "Seus arquivos e apps"
        case .system: "Sistema e dados de apps"
        }
    }
}

extension Kind {
    var label: String {
        switch self {
        case .regenerable: "Regenerável"
        case .stale: "Parado há muito tempo"
        case .global: "Instalações globais"
        }
    }
    var explanation: String {
        switch self {
        case .regenerable: "Caches, dependências e builds que as ferramentas criam de novo."
        case .stale: "Apps, arquivos grandes e instaladores que ninguém abre há meses."
        case .global: "Ferramentas compartilhadas por todos os projetos. Cada uma sai com seu próprio comando."
        }
    }
}

extension Int64 {
    var gb: String {
        formatted(.byteCount(style: .file, allowedUnits: [.gb, .mb, .kb]).locale(Locale(identifier: "pt_BR")))
    }
}
