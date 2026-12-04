import Foundation

/// Cista logika drsnika z dvema rocajema (`OutlyRangeHistogramSlider`), brez SwiftUI, da jo da preveriti test.
/// Vse vrednosti so v tockah (x) oziroma v enotah drsnika; `min <= max` in meje razpona drzi `nastavi`.
enum RangeSliderLogika {
    enum Rocaj: Equatable {
        case spodnji
        case zgornji
    }

    /// Vrednost za polozaj `x` (0 ... usable), zaokrozena na `step` in v mejah razpona.
    static func vrednost(zaX x: Double, usable: Double, range: ClosedRange<Double>, step: Double) -> Double {
        let span = max(range.upperBound - range.lowerBound, 0.000_001)
        let t = min(max(x, 0), usable) / max(usable, 1)
        let surova = range.lowerBound + t * span
        let zaokrozena = step > 0 ? (surova / step).rounded() * step : surova
        return min(max(zaokrozena, range.lowerBound), range.upperBound)
    }

    /// Kateri rocaj poteg premika. Rocaja narazen: blizji prstu. Prekrita (oba na istem mestu, npr. na
    /// desnem robu): odloca smer poteza (levo = spodnji, desno = zgornji); `nil`, dokler prst ni
    /// zares premaknjen (`prag` tock), da rocaj ne skoci v napacno smer.
    static func izberi(dotikX: Double, xSpodnji: Double, xZgornji: Double, premik: Double,
                       prekrivanje: Double = 1, prag: Double = 2) -> Rocaj? {
        if abs(xZgornji - xSpodnji) > prekrivanje {
            let dS = abs(dotikX - xSpodnji)
            let dZ = abs(dotikX - xZgornji)
            if dS < dZ { return .spodnji }
            if dZ < dS { return .zgornji }
        }
        if premik < -prag { return .spodnji }
        if premik > prag { return .zgornji }
        return nil
    }

    /// Nastavi izbrani rocaj; nikoli ne prestopi drugega (min <= max).
    static func nastavi(_ rocaj: Rocaj, nova: Double, spodnji: Double, zgornji: Double) -> (spodnji: Double, zgornji: Double) {
        switch rocaj {
        case .spodnji: return (min(nova, zgornji), zgornji)
        case .zgornji: return (spodnji, max(nova, spodnji))
        }
    }

    /// En korak (VoiceOver gor/dol): `smer` +1 ali -1; v mejah razpona in drugega rocaja.
    static func korak(_ rocaj: Rocaj, smer: Double, spodnji: Double, zgornji: Double,
                      range: ClosedRange<Double>, step: Double) -> (spodnji: Double, zgornji: Double) {
        let trenutna = rocaj == .spodnji ? spodnji : zgornji
        let nova = min(max(trenutna + smer * step, range.lowerBound), range.upperBound)
        return nastavi(rocaj, nova: nova, spodnji: spodnji, zgornji: zgornji)
    }
}
