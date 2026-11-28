import SwiftUI

/// Zavrnjeni skeni NA TEM TELEFONU (backend issue #444 B3): ura, razlog (isti naslov kot na kartici rezultata), kratka koda
/// vstopnice in ime imetnika, ce ga telefon pozna; pri vec aktivnih dogodkih se naslov dogodka. Najnovejsi zgoraj, najvec 200.
/// Shranjeno samo na telefonu (SkenZavrnjeniShramba), surove vsebine QR ni.
@MainActor
struct SkenZavrnjeniView: View {
    @ObservedObject var seja: SkenSeja
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let zapisi = seja.zavrnjeniZaPrikaz()
        // Naslov dogodka samo, ce je aktivnih vec (pri enem je naslov ze v vrstici skenerja).
        let naslovi: [Int: String] = seja.aktivni.count > 1
            ? Dictionary(seja.aktivni.map { ($0.id, $0.title) }, uniquingKeysWith: { prvi, _ in prvi })
            : [:]
        return NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Only refused scans from this phone are listed. They are removed after the event.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))

                        if zapisi.isEmpty {
                            Text("No refused scans")
                                .font(.headline)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 40)
                        }

                        ForEach(zapisi) { z in
                            vrstica(z, naslovDogodka: z.dogodekId.flatMap { naslovi[$0] })
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("Refused scans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func podvrstica(_ z: SkenZavrnjen) -> String {
        var deli = [SkenPrikaz.cas(z.ob)]
        if let t = z.kdaj { deli.append(String(localized: "First scanned at \(SkenPrikaz.cas(t))")) }
        if let koda = z.kratkaKoda { deli.append(koda) }
        if let ime = z.imetnik { deli.append(ime) }
        return deli.joined(separator: " · ")
    }

    private func vrstica(_ z: SkenZavrnjen, naslovDogodka: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "xmark.octagon.fill")
                .foregroundColor(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: SkenRazlogZavrnitve.naslov(z.razlog))
                    .font(.headline)
                    .foregroundColor(.white)
                // »ura · First scanned at … · koda · ime« (isto kot splet); stavka se ne sestavlja iz delov, deli so samostojni nizi.
                Text(verbatim: podvrstica(z))
                    .font(.footnote)
                    .foregroundColor(.white.opacity(0.65))
                if let naslovDogodka {
                    Text(verbatim: naslovDogodka)
                        .font(.footnote)
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
