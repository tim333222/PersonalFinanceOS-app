import Foundation

/// Hochrechnung der Steuern aufs Jahr und kleine Hilfen für die Prognose.
public enum TaxForecast {

    /// Bisher + geplanter Monatsbetrag für die noch fehlenden Monate.
    public static func annualize(ytd: Decimal, monthly: Decimal, monthsCovered: Int) -> Decimal {
        ytd + monthly * Decimal(max(0, 12 - monthsCovered))
    }

    /// Bis Ende des Monats `month` sollte dieser Anteil der Jahressteuer zurückgelegt sein.
    public static func reserveDue(total: Decimal, month: Int) -> Decimal {
        total * Decimal(min(max(month, 0), 12)) / 12
    }

    /// Noch möglicher 3a-Betrag und die Steuerersparnis, wenn er eingezahlt wird.
    public static func pillar3aOpportunity(_ input: SwissTax.Input) -> (room: Decimal, saving: Decimal) {
        let lim = SwissTax.limits(year: input.year)
        let earned = input.netSalary + input.sideIncome + input.otherIncome
        let max3a = input.hasPensionFund ? lim.pillar3aWithPensionFund : min(earned * 20 / 100, lim.pillar3aWithoutPensionFundMax)
        let room = max(0, max3a - max(0, input.pillar3a))
        guard room > 0 else { return (0, 0) }
        var full = input
        full.pillar3a = max3a
        let saving = SwissTax.estimate(input).total - SwissTax.estimate(full).total
        return (room, max(0, saving))
    }
}
