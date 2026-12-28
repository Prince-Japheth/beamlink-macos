import Foundation

/// Seasons of the Christian church year. The rest of the year keeps the everyday BeamLink icon.
public enum Season: String, CaseIterable, Sendable {
    case advent
    case christmas
    case epiphany
    case lent
    case holyweek
    case easter
    case pentecost
}

public enum ChurchYear {
    /// Western Easter Sunday (Meeus/Jones/Butcher).
    public static func easter(year: Int) -> DateComponents {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return DateComponents(year: year, month: n / 31, day: n % 31 + 1)
    }

    /// Fourth Sunday before Christmas Day.
    public static func advent(year: Int, calendar: Calendar = .current) -> Date? {
        guard let christmas = calendar.date(from: DateComponents(year: year, month: 12, day: 25)) else {
            return nil
        }
        let weekday = calendar.component(.weekday, from: christmas) // 1 = Sun ... 7 = Sat
        let daysSinceSunday = weekday == 1 ? 7 : weekday - 1
        return calendar.date(byAdding: .day, value: -(daysSinceSunday + 21), to: christmas)
    }

    /// Returns the active Christian season for `date`, or `nil` for Ordinary Time.
    public static func season(on date: Date = Date(), calendar: Calendar = .current) -> Season? {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = comps.year, let month = comps.month, let day = comps.day else { return nil }
        let startOfToday = calendar.startOfDay(for: date)

        if (month == 12 && day >= 15) || (month == 1 && day <= 5) {
            return .christmas
        }
        if let adventStart = advent(year: year, calendar: calendar),
           startOfToday >= calendar.startOfDay(for: adventStart) {
            return .advent
        }
        if month == 1 && day <= 12 {
            return .epiphany
        }
        if let easterDate = calendar.date(from: easter(year: year)) {
            let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: easterDate), to: startOfToday).day ?? 999
            if (-46 ... -8).contains(diff) { return .lent }
            if (-7 ... -1).contains(diff) { return .holyweek }
            if (0 ... 48).contains(diff) { return .easter }
            if (49 ... 55).contains(diff) { return .pentecost }
        }
        return nil
    }
}

