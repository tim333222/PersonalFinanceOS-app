// swift-tools-version:5.9
// Personal Finance OS – native, lokale Finanzzentrale für macOS.
//
// Modulgrenzen (siehe docs/ARCHITEKTUR.md):
//   FinanceCore    – reine Fachlogik (keine UI, kein Netzwerk, keine Datenbank). Vollständig getestet.
//   FinanceStore   – lokale SQLite-Datenbank, Audit-Trail, Backup, Export.
//   FinanceImport  – lokale Dokumentverarbeitung (PDFKit, Vision-OCR, XLSX, CSV) → Importvorschläge.
//
// Datenschutz: Die App hat KEINE Netzwerkfunktionen und keine API-Anbindungen. Alle Daten (inkl. Kurse,
// Wechselkurse, 3a-Maximalbeträge) kommen ausschliesslich aus manuell importierten Dokumenten oder Eingaben.
// Der Test `PrivacyGuardTests` schlägt fehl, sobald Netzwerk-APIs im Quellcode auftauchen.
//   FinanceApp     – SwiftUI-Oberfläche.

import PackageDescription

let package = Package(
    name: "PersonalFinanceOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PersonalFinanceOS", targets: ["FinanceApp"])
    ],
    targets: [
        .target(name: "FinanceCore"),
        .target(
            name: "FinanceStore",
            dependencies: ["FinanceCore"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(name: "FinanceImport", dependencies: ["FinanceCore"]),
        .executableTarget(
            name: "FinanceApp",
            dependencies: ["FinanceCore", "FinanceStore", "FinanceImport"]
        ),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"]),
        .testTarget(name: "FinanceStoreTests", dependencies: ["FinanceStore", "FinanceCore"]),
        .testTarget(name: "FinanceImportTests", dependencies: ["FinanceImport", "FinanceCore"])
    ]
)
