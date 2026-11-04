import FinanceCore

extension AccountType {
    var symbol: String {
        switch self {
        case .checking: return "building.columns"
        case .savings: return "banknote"
        case .cash: return "dollarsign.circle"
        case .creditCard: return "creditcard"
        case .brokerage: return "chart.line.uptrend.xyaxis"
        case .pillar3a: return "shield.lefthalf.filled"
        case .vestedBenefits: return "shield"
        case .otherAsset: return "shippingbox"
        case .otherLiability: return "minus.circle"
        case .mortgage: return "house"
        }
    }
}
