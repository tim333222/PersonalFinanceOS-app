// swift-tools-version:5.9
// Personal Finance OS – native, lokale Finanzzentrale für macOS.
//
// Modulgrenzen (siehe docs/ARCHITEKTUR.md):
//   FinanceCore    – reine Fachlogik (keine UI, kein Netzwerk, keine Datenbank). Vollständig getestet.
//   FinanceStore   – lokale SQLite-Datenbank, Audit-Trail, Backup, Export.
//   FinanceImport  – lokale Dokumentverarbeitung (PDFKit, Vision-OCR, XLSX, CSV) → Importvorschläge.
//   FinanceMarket  – EINZIGES Modul mit Internetzugriff: öffentliche Kurse und Wechselkurse.
//                    Nur Foundation, keine Abhängigkeit zu Core/Store/Import. Nur Kennungen (Ticker, ISIN,
//                    Währung) verlassen das Gerät, nur freigegebene Hosts. Erzwungen durch PrivacyGuardTests.
//   FinanceLLM     – lokales Sprachmodell Qwen3-8B (MLX), geteilt mit der Mitschrift-App. Lädt nur aus einem Ordner
//                    auf diesem Mac, nie aus dem Internet. Einzige externe Abhängigkeit (mlx-swift-lm), Entscheid 12/2026.
//   FinanceApp     – SwiftUI-Oberfläche.

import PackageDescription

let package = Package(
    name: "PersonalFinanceOS",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PersonalFinanceOS", targets: ["FinanceApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "2.31.3")),
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.31.3"))
    ],
    targets: [
        .target(name: "FinanceCore"),
        .target(
            name: "FinanceStore",
            dependencies: ["FinanceCore"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .target(name: "FinanceImport", dependencies: ["FinanceCore"]),
        .target(name: "FinanceMarket"),
        .target(
            name: "FinanceLLM",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLX", package: "mlx-swift")
            ]
        ),
        .executableTarget(
            name: "FinanceApp",
            dependencies: ["FinanceCore", "FinanceStore", "FinanceImport", "FinanceMarket", "FinanceLLM"]
        ),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"]),
        .testTarget(name: "FinanceStoreTests", dependencies: ["FinanceStore", "FinanceCore"]),
        .testTarget(name: "FinanceImportTests", dependencies: ["FinanceImport", "FinanceCore"]),
        .testTarget(name: "FinanceMarketTests", dependencies: ["FinanceMarket"])
    ]
)
