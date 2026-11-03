import FinanceCore

/// SwiftUI besitzt einen eigenen Typ `Transaction` (für Animationen). Innerhalb der App meint
/// `Transaction` immer die Buchung aus FinanceCore – Deklarationen im eigenen Modul haben Vorrang.
typealias Transaction = FinanceCore.Transaction
