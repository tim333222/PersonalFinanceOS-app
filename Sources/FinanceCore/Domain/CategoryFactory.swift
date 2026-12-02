import Foundation

/// Eigene Kategorien anlegen (Durchsicht, Einstellungen): eindeutige ID, keine Doppelnamen.
public enum CategoryFactory {
    public enum Problem: Error, Equatable { case emptyName, duplicateName(String) }

    public static func make(name rawName: String, group: CategoryGroup, isIncome: Bool,
                            existing: [FinanceCategory]) -> Result<FinanceCategory, Problem> {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = TextNormalizer.normalize(name)
        guard !key.isEmpty else { return .failure(.emptyName) }
        if let same = existing.first(where: { !$0.isArchived && TextNormalizer.normalize($0.name) == key }) {
            return .failure(.duplicateName(same.name))
        }
        let base = "eigen_" + key.lowercased().replacingOccurrences(of: " ", with: "_")
        var id = base
        var n = 2
        while existing.contains(where: { $0.id == id }) { id = "\(base)_\(n)"; n += 1 }
        return .success(FinanceCategory(id: id, name: name, group: isIncome ? .einkommen : group, isIncome: isIncome))
    }
}
