import SwiftUI
import UIKit
import AVFoundation
import Accessibility

/// Skener QR za vrata, ki dela tudi brez povezave (backend issue #86).
///
/// 1. Vratar NE izbira dogodka (8. 10. 2026): skener se odpre takoj. Aktivni so dogodki kluba od 12 h pred zacetkom do 6 h po koncu;
///    dogodek pove koda QR. Javni kljuc in seznami vstopnic aktivnih dogodkov se prenesejo na telefon (in osvezujejo na ~2 min).
///    Brez aktivnega dogodka zaslon pove, kdaj se odpre naslednji.
/// 2. Koda v2 se preveri LOKALNO (podpis Ed25519, dogodek, seznam, ze skenirano na tem telefonu): zeleno takoj,
///    sken gre v trajno vrsto, ki se poslje prek scan-batch takoj in periodicno. Streznik ostane razsodnik.
/// 3. Stara koda v1 se na telefonu ne da preveriti: s povezavo jo preveri obstojec POST /scan, brez nje je rumeno.
///
/// Vse odlocanje je v SkenSeja (testirano); ta zaslon samo kaze stanje: povezava, stevilo cakajocih, cas zadnjega prenosa seznama.
/// Na vratih (varnostni pregled 5. 10. 2026): zaslon med odprtim skenerjem ne ugasne, svetilka za temne prostore, kamera se po
/// prekinitvi (klic, Control Center, reset medijskih storitev, vrnitev v ospredje) zazene znova.
///
/// Brez gumba »Next« (backend issue #444 A v3 / v3.1): kamera bere naprej, NOVA koda se obdela takoj in njena kartica zamenja prejsnjo (ena koda
/// naenkrat). Pravila ponovnega pojava so v SkenPrisotnost (cista logika, testirana); ta zaslon samo izvede ukrep in kaze stanje:
///  - zelena kartica je STROGO kratka: najpozneje 2,5 s (tudi VIP/guest list), prej ob prvi vrzeli kode (>= 0,3 s), ne prej kot 1,5 s, ce koda
///    odide; podatke gosta ima potem vrstica »Last let in: …« pri stevcih;
///  - dokler je ista koda po zeleni se v kadru ali se vrne po vrzeli: RUMENA »SAME TICKET STILL IN FRAME« (ne steje, brez haptike);
///    vrnitev po odsotnosti (>= 0,8 s) ali po prekinitvi kamere: RDECA »SAME TICKET AGAIN« (steje kot refused); ista koda dvakrat v okvirju:
///    RDECA »SAME TICKET TWICE« (steje, kode ne zapise kot rdece); vec razlicnih kod: RUMENA »One ticket at a time«;
///  - rdeca ostane >= 6 s in dokler je koda prisotna, 2 s po rdeci/rumeni se nobena nova koda ne odloci; kartica po rdeci ima vrstico
///    »Previous scan: REFUSED (…)«; rumeno z »Let in« ostane do »Let in« ali »Skip« (»Let in« samo, dokler je koda v kadru), obvestila gredo
///    med njo kot vrstice na kartici; med listom zavrnjenih, »Conflicts« in dialogom je odlocanje ustavljeno (»Scanning paused«).
@MainActor
struct QRScannerView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var seja: SkenSeja
    @State private var omrezje = SkenOmrezje()

    /// Kartica rezultata (spremeni se samo ob odlocitvi / zaprtju, ne ob vsakem okvirju kamere).
    @State private var kartica: Kartica?
    /// Casovnik, ki kartico skrije sam (A3v2); nova odlocitev ali dotik ga preklice.
    @State private var skritje: Task<Void, Never>?
    /// Zadnji spuscen gost (A v3): vrstica »Last let in: …« pri stevcih, do naslednjega spuscenega gosta (ne glede na to, ali je kartica ze skrita).
    @State private var zadnjiLetIn: ZadnjiLetIn?
    /// Zadnja rdeca odlocitev: kartica, ki ji v 6 s sledi, ima vrstico »Previous scan: REFUSED (razlog) N s ago«.
    @State private var zadnjaRdeca: ZadnjaRdeca?

    struct ZadnjiLetIn { let imetnik: String?; let vip: String?; let guestList: String?; let ob: Date }
    struct ZadnjaRdeca { let naslov: String; let ob: Date }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Kartica rezultata s kodo (za prisotnost) in casom odlocitve (ura s sekundami, SkenPrisotnost.karticaPotekla).
    struct Kartica: Identifiable {
        let id = UUID()
        let prikaz: SkenPrikaz
        let koda: String?
        let ob: Date
        /// »Previous scan: REFUSED (…) N s ago«, ce je kartica sledila rdeci v 6 s.
        var prejsnjiSken: String? = nil
        /// Obvestila, ki so prisla med to (rdeco ali »Let in«) kartico: »SAME TICKET STILL IN FRAME«, »TWICE«, vrnitve drugih kod.
        var vrstice: [String] = []
    }
    /// Ena koda naenkrat (ni prikazano; »Checking…« kaze seja samo ob spletnem preverjanju).
    @State private var obdelava = false
    @State private var dovoljenje: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var pokaziKonflikte = false
    @State private var pokaziZavrnjene = false
    /// Koda v1, ki jo vratar zeli spustiti sam: najprej potrdi (P4), sele nato gre v vrsto.
    @State private var zaPotrditev: String?
    /// Prisotnost kod in odlocitve (zadnjih 10): razred (referenca), NE vrednostni tip in NE @Published - okvirji prihajajo ~30x/s in ne
    /// smejo osvezevati zaslona (iOS trdo pravilo 5). Zaslon se osvezi samo ob spremembi kartice ali namiga.
    @State private var prisotnost = SkenPrisotnost()
    @State private var svetilka = false
    private static let imaSvetilko = AVCaptureDevice.default(for: .video)?.hasTorch ?? false
    /// Povecanje = kamera naj se zazene znova, ce ne tece (vrnitev v ospredje).
    @State private var zagonKamere = 0

    /// `clubId`: klub, v katerem vratar dela (MyClubDetailView). Vrsta skenov je shranjena po klubu.
    init(clubId: Int? = nil) {
        _seja = StateObject(wrappedValue: SkenSeja(klubId: clubId ?? IzbraniKlub.id ?? 0, api: SkenApiZivi()))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if seja.aktivni.isEmpty {
                brezDogodka
            } else {
                skener
            }
        }
        .navigationTitle(naslovZaslona)
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !seja.konflikti.isEmpty {
                    Button { pokaziKonflikte = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                            Text("\(seja.konflikti.count)")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.orange)
                    }
                    .accessibilityLabel(Text("Conflicts"))
                }
                if !seja.aktivni.isEmpty && dovoljenje == .authorized && Self.imaSvetilko {
                    Button { svetilka.toggle() } label: {
                        Image(systemName: svetilka ? "flashlight.on.fill" : "flashlight.off.fill")
                            .foregroundColor(svetilka ? .yellow : .white)
                    }
                    .accessibilityLabel(Text("Flashlight"))
                }
                if !seja.aktivni.isEmpty {
                    // Dosegljivo tudi med skeniranjem: klub je dogodek objavil ali prestavil, telefon pa ima star seznam dogodkov.
                    Button { Task { await seja.naloziDogodke() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(seja.dogodkiNalaga)
                        .accessibilityLabel(Text("Reload events"))
                }
            }
        }
        .sheet(isPresented: $pokaziKonflikte) {
            SkenKonfliktiView(seja: seja)
        }
        .sheet(isPresented: $pokaziZavrnjene) {
            SkenZavrnjeniView(seja: seja)
        }
        .confirmationDialog("Let this guest in?", isPresented: Binding(get: { zaPotrditev != nil }, set: { if !$0 { zaPotrditev = nil } }),
                            titleVisibility: .visible) {
            Button("Let in") {
                // »Let in« deluje samo, dokler je koda v kadru (prisotnost se med dialogom osvezuje): ce je gost odsel, se ne zgodi nic.
                if let qr = zaPotrditev, prisotnost.jePrisotna(qr, zdaj: Date()), !prisotnost.jeBilDvojniOkvir(qr, zdaj: Date()) {
                    let p = seja.spustiRocno(qr: qr)
                    // Rocni »Let in« je zelena odlocitev (vrnitev kode = SAME TICKET AGAIN); rdeca (ze skenirano ...) je rdeca.
                    let zdaj = Date()
                    if p.barva == .zeleno {
                        prisotnost.zelena(qr, zdaj: zdaj, imetnik: nil, serial: p.serial, dogodekId: p.dogodekId)
                    } else {
                        prisotnost.rdecaOdlocitev(qr, zdaj: zdaj, prikaz: p)
                    }
                    pokazi(p, koda: qr)
                    haptika(p.barva)
                    napovejRezultat(p)
                }
                zaPotrditev = nil
            }
            Button("Cancel", role: .cancel) { zaPotrditev = nil }
        } message: {
            Text("This code could not be checked on the phone. The server checks it later; if it is not valid, it shows up under Conflicts.")
        }
        .task {
            if dovoljenje == .notDetermined {
                let ok = await AVCaptureDevice.requestAccess(for: .video)
                dovoljenje = ok ? .authorized : .denied
            }
        }
        .task { await zacniSejo() }
        .onChange(of: seja.aktivni.isEmpty) { _, prazen in
            // Okno zadnjega dogodka se je zaprlo: skener izgine, zato ne ostane odprt rezultat, zadrzek ali prizgana svetilka.
            if prazen {
                zapriKartico()
                zadnjiLetIn = nil
                zadnjaRdeca = nil
                prisotnost.pocisti()
                svetilka = false
            }
        }
        .onAppear {
            // Vratar telefona med vecerom ne dotika: zaslon ne sme ugasniti (velja samo, dokler je skener odprt).
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { _, faza in
            if faza == .active {
                seja.takojOsvezi()
                UIApplication.shared.isIdleTimerDisabled = true
                zagonKamere += 1
            } else if faza == .background {
                // Samo ozadje (kamera se ustavi). NE .inactive (Low Battery, Control Center, Face ID: kamera tece naprej, zelena bi sicer
                // ugasnila brez razloga); prekinitve seje kamere javi KameraQRController.
                prekinitevKamere()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            svetilka = false
            skritje?.cancel()
            // Kartica s casovnikom se ob odhodu zapre (sicer bi ob vrnitvi ostala stara); kartica z odlocitvijo vratarja ostane.
            if kartica?.prikaz.trajanjeKartice != nil { kartica = nil }
            omrezje.ustavi()
            seja.ustavi()
            // Zadnji poskus pred odhodom (spostuje odmik zasedene baze, #108); kar ostane, je na disku in se poslje ob naslednjem odprtju skenerja.
            let s = seja
            Task { await s.posljiObOdhodu() }
        }
    }

    /// En aktivni dogodek: njegov naslov; vec: »2 events« (naslovi so v statusni vrstici); nobenega: »Scan tickets«.
    private var naslovZaslona: String {
        switch seja.aktivni.count {
        case 0: return String(localized: "Scan tickets")
        case 1: return seja.aktivni[0].title
        case let n: return String(localized: "\(n) events")
        }
    }

    /// Poveze sejo z zetonom in uporabnikom, zazene tik (posiljanje, osvezevanje) in nalozi dogodke.
    private func zacniSejo() async {
        let store: SessionStore = session
        seja.zeton = { [weak store] in store?.token ?? "" }
        seja.uporabnikId = store.me?.id
        seja.zacni()
        let s = seja
        omrezje.zacni { gor in s.omrezjeSpremenjeno(gor: gor) }
        await seja.naloziDogodke()
    }

    // MARK: - Brez aktivnega dogodka

    private var brezDogodka: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                stanjeVrstica(prikaziSeznam: false)

                if seja.dostopOdvzet {
                    EmptyView()   // razlog pove statusna vrstica
                } else if !seja.dogodkiNalozeni {
                    HStack { Spacer(); ProgressView().tint(.white); Spacer() }.padding(.vertical, 30)
                } else if let napaka = seja.dogodkiNapaka {
                    VStack(spacing: 10) {
                        Text(verbatim: napaka).foregroundColor(.red).font(.subheadline).multilineTextAlignment(.center)
                        gumbPonovnoNalozi
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 34))
                            .foregroundColor(.white.opacity(0.6))
                        Text("No event right now")
                            .font(.headline).foregroundColor(.white)
                        Text("Scanning opens \(Int(SkenOkno.predZacetkom / 3600)) hours before the event starts.")
                            .font(.subheadline).foregroundColor(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                        if let n = seja.naslednji, let od = SkenOkno.odprtoOd(n) {
                            Text(verbatim: String(localized: "Next: \(n.title) · scanning from \(SkenPrikaz.casPrenosa(od))"))
                                .font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                        }
                        if let t = seja.dogodkiPosodobljeni {
                            Text("Events updated \(SkenPrikaz.casPrenosa(t))")
                                .font(.footnote).foregroundColor(.white.opacity(0.5))
                        }
                        gumbPonovnoNalozi.padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
    }

    private var gumbPonovnoNalozi: some View {
        Button {
            Task { await seja.naloziDogodke() }
        } label: {
            HStack(spacing: 8) {
                if seja.dogodkiNalaga { ProgressView().tint(.white) }
                Text("Reload events")
            }
            .foregroundColor(.white)
        }
        .disabled(seja.dogodkiNalaga)
    }

    // MARK: - Skener

    private var skener: some View {
        ZStack {
            if dovoljenje == .authorized {
                KameraQR(svetilka: svetilka, zagon: zagonKamere, onPrekinitev: { prekinitevKamere() }) { kode in obravnavaj(kode) }
                    .ignoresSafeArea()
                RoundedRectangle(cornerRadius: 22)
                    .stroke(Color.white.opacity(0.9), lineWidth: 3)
                    .frame(width: 240, height: 240)
            } else if dovoljenje == .notDetermined {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text("Asking for camera access…").foregroundColor(.white.opacity(0.7))
                }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "camera.fill").font(.system(size: 40)).foregroundColor(.outlyBlue)
                    Text("Camera access is off")
                        .font(.headline).foregroundColor(.white)
                    Text("Allow the camera in Settings → Outly to scan tickets at the door.")
                        .font(.subheadline).foregroundColor(.white.opacity(0.7)).multilineTextAlignment(.center)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .foregroundColor(.outlyBlue)
                }
                .padding(30)
            }

            VStack(spacing: 10) {
                stanjeVrstica(prikaziSeznam: true)
                pripravaOpozorilo
                Spacer()
                if seja.preverjaNaStrezniku {
                    HStack(spacing: 10) { ProgressView().tint(.white); Text("Checking…").foregroundColor(.white) }
                        .padding(14)
                        .frame(maxWidth: .infinity)
                        .background(Color.black.opacity(0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if let k = kartica {
                    rezultatKartica(k)
                        .id(k.id)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                } else if dovoljenje == .authorized {
                    // Namig: premor (list, dialog) ali privzeti namig. (»One ticket at a time« je rumena kartica na mestu rezultata.)
                    Text(LocalizedStringKey(namigBesedilo))
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    /// Vedno vidno: povezava, koliko skenov caka, cas zadnjega prenosa seznama (+ stevec vstopov).
    private func stanjeVrstica(prikaziSeznam: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if prikaziSeznam && seja.aktivni.count > 1 {
                ForEach(seja.aktivni) { d in
                    Text(verbatim: d.title).lineLimit(1)
                }
            }
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(seja.povezava ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(LocalizedStringKey(seja.povezava ? "Online" : "Offline"))
                }
                if seja.cakajoce > 0 {
                    Text("\(seja.cakajoce) waiting").foregroundColor(.orange)
                } else {
                    Text("All sent").foregroundColor(.white.opacity(0.6))
                }
                Spacer()
                if prikaziSeznam {
                    Text("\(seja.sprejeti) in").foregroundColor(.green)
                    // Dotik rdece stevilke odpre seznam zavrnjenih (B3); zelena stevilka ni gumb. Tarca 44 pt brez spremembe videza.
                    Button { pokaziZavrnjene = true } label: {
                        Text("\(seja.zavrnjeni) refused").foregroundColor(.red)
                            .contentShape(Rectangle().inset(by: -14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("Shows the refused scans"))
                }
            }
            if prikaziSeznam, let l = zadnjiLetIn {
                // »Last let in: imetnik · VIP/miza · HH:MM:SS (N s ago)«: starost se osvezi vsako sekundo brez stanja zaslona.
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(verbatim: SkenPrikaz.zadnjiLetIn(imetnik: l.imetnik, vip: l.vip, guestList: l.guestList, ob: l.ob, zdaj: ctx.date))
                        .foregroundColor(.white.opacity(0.75))
                }
            }
            if prikaziSeznam {
                if let t = seja.zadnjiPrenos {
                    // M11: ce seznam ni od danes, je zraven datum (sicer »List updated 23:40« zjutraj izgleda svez).
                    Text("List updated \(SkenPrikaz.casPrenosa(t))")
                        .foregroundColor(seja.seznamStar ? .orange : .white.opacity(0.6))
                } else {
                    Text("List not downloaded").foregroundColor(.white.opacity(0.6))
                }
                if seja.seznamStar {
                    Text("The list could not be refreshed for a while. Tickets bought or refunded since then are not in it.")
                        .foregroundColor(.orange)
                }
            }
            if seja.dostopOdvzet {
                Text("You are no longer on this club's team. The downloaded lists were removed from this phone.")
                    .foregroundColor(.red)
            }
            if seja.uraNapacna {
                // Okno skeniranja se racuna po uri telefona: pri napacni uri je »NOT TODAY'S EVENT« lahko napacen.
                Text("The time on this phone is wrong — check date and time settings.")
                    .foregroundColor(.red)
            }
            if !seja.zapisOK {
                Text("Scans could not be saved on this phone. Free up storage space.")
                    .foregroundColor(.red)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundColor(.white.opacity(0.9))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var pripravaOpozorilo: some View {
        switch seja.priprava {
        case .nalaga:
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("Downloading the ticket list…").foregroundColor(.white)
            }
            .font(.footnote.weight(.semibold))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .manjkaPodatkov(let sporocilo):
            VStack(alignment: .leading, spacing: 6) {
                Text("Offline check is not ready")
                    .font(.footnote.weight(.bold)).foregroundColor(.yellow)
                Text(verbatim: sporocilo)
                    .font(.footnote).foregroundColor(.white.opacity(0.8))
                Text("Until the list is downloaded, tickets can only be checked with a connection.")
                    .font(.footnote).foregroundColor(.white.opacity(0.8))
                Button("Try again") {
                    Task { await seja.naloziDogodke() }
                }
                .font(.footnote.weight(.bold)).foregroundColor(.white)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.65))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        default:
            EmptyView()
        }
    }

    // MARK: - Rezultat

    private func rezultatKartica(_ k: Kartica) -> some View {
        let p = k.prikaz
        let barva: Color = p.barva == .zeleno ? .green : (p.barva == .rdece ? .red : .yellow)
        let ikona = p.barva == .zeleno ? "checkmark.circle.fill" : (p.barva == .rdece ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: ikona)
                    .font(.system(size: 32))
                    .foregroundColor(barva)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: p.naslov)
                        .font(.headline).foregroundColor(.white)
                    if !p.podnaslov.isEmpty {
                        Text(verbatim: p.podnaslov)
                            .font(.subheadline).foregroundColor(.white.opacity(0.8))
                    }
                }
                Spacer(minLength: 0)
                // Ura odlocitve s sekundami: vratar opazi zamenjavo zelena -> zelena (backend issue #444 A3v2).
                Text(verbatim: SkenPrikaz.casSekunde(k.ob))
                    .font(.footnote.monospacedDigit())
                    .foregroundColor(.white.opacity(0.65))
                // Gumb za zapiranje (dostopnost; dotik kartice jo zapre tudi sam). Kartica z odlocitvijo (»Let in« / »Skip«) ga nima.
                if p.trajanjeKartice != nil {
                    Button { zapriKartico() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.7))
                            .frame(width: 14, height: 14)
                            // Tarca 44 x 44 pt brez spremembe videza: 14 + 2 x 15.
                            .contentShape(Rectangle().inset(by: -15))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Close"))
                }
            }

            if let o = p.opomba {
                Text(verbatim: o)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // VIP (backend 025): vratar/bar takoj vidi VIP, mizo in paket - tudi pri ze skenirani vstopnici.
            if let vip = p.vip {
                HStack(spacing: 10) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.black)
                    Text(verbatim: vip)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(.black)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Color.vipZlata)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Guest lista (backend 8. 10. 2026): vratar vidi, da gre za gosta z liste (in cigav je).
            if let gl = p.guestList {
                HStack(spacing: 10) {
                    Image(systemName: "list.clipboard.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(.black)
                    Text(verbatim: gl)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(.black)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Rumeno: aplikacija gosta ne spusti sama. Vratar odloci; sken gre v vrsto in ga streznik preveri naknadno.
            ForEach(k.vrstice, id: \.self) { v in
                Text(verbatim: v)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let prejsnji = k.prejsnjiSken {
                Text(verbatim: prejsnji)
                    .font(.footnote)
                    .foregroundColor(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Kartica ostane do »Let in« ali »Skip«; dokler je odprta, se nove kode ne obdelujejo (A4). »Let in« deluje samo, dokler je koda
            // kartice v kadru (sicer onemogocen z namigom »Show the code again«); na kartici »Shown N s ago«.
            if p.ponudiVstop {
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    let prisotna = prisotnost.jePrisotna(p.qr, zdaj: ctx.date) && !prisotnost.jeBilDvojniOkvir(p.qr, zdaj: ctx.date)
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            if let staro = SkenPrikaz.staroPred(k.ob, zdaj: ctx.date) {
                                Text("Shown \(staro)")
                                    .font(.footnote)
                                    .foregroundColor(.white.opacity(0.65))
                            }
                            if !prisotna {
                                Text("Show the code again")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.yellow)
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 10) {
                            Button {
                                zapriKartico()
                            } label: {
                                Text("Skip")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                                    .background(Color.white.opacity(0.15))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            if let qr = p.qr {
                                Button {
                                    zaPotrditev = qr
                                } label: {
                                    Text("Let in")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(.black)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(Color.white.opacity(prisotna ? 1 : 0.35))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .disabled(!prisotna)
                            } else {
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(barva.opacity(0.25))
        .background(Color.black.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // Dotik kartice jo zapre takoj (A3); kartica z odlocitvijo vratarja (»Let in« / »Skip«) se zapre samo z gumbom.
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { if p.trajanjeKartice != nil { zapriKartico() } }
    }

    /// Odlocanje je ustavljeno (S4): list »Refused scans«, »Conflicts« ali potrditveni dialog je odprt. Prisotnost se vseeno osvezuje.
    private var pauzirano: Bool { zaPotrditev != nil || pokaziKonflikte || pokaziZavrnjene }

    private var namigBesedilo: String {
        pauzirano ? "Scanning paused" : "Point the camera at the ticket's QR code"
    }

    /// Pokaze rezultat. Kartica zamenja prejsnjo (kratka animacija, samo opacity/scale; brez nje ob »Reduce Motion«). Casovnik jo skrije
    /// po pravilih SkenPrisotnost.karticaPotekla (zelena: najpozneje 2,5 s, prej ob vrzeli kode; rdeca: >= 6 s in dokler je prisotna).
    private func pokazi(_ p: SkenPrikaz, koda: String?) {
        skritje?.cancel()
        skritje = nil
        let zdaj = Date()
        var k = Kartica(prikaz: p, koda: koda, ob: zdaj)
        k.prejsnjiSken = zadnjaRdeca.flatMap { SkenPrikaz.prejsnjiSken(razlog: $0.naslov, ob: $0.ob, zdaj: zdaj) }
        if p.vrsta == .navadna {
            if p.barva == .rdece { zadnjaRdeca = ZadnjaRdeca(naslov: p.naslov, ob: zdaj) }
            if p.barva == .zeleno { zadnjiLetIn = ZadnjiLetIn(imetnik: p.imetnik, vip: p.vip, guestList: p.guestList, ob: zdaj) }
        }
        if reduceMotion { kartica = k } else { withAnimation(.easeOut(duration: 0.18)) { kartica = k } }
        guard p.trajanjeKartice != nil else { return }
        let id = k.id
        skritje = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let t = kartica, t.id == id else { return }
                if prisotnost.karticaPotekla(t.prikaz, koda: t.koda, odlocenoOb: t.ob, zdaj: Date()) {
                    if reduceMotion { kartica = nil } else { withAnimation(.easeOut(duration: 0.18)) { kartica = nil } }
                    return
                }
            }
        }
    }

    /// Obvestilo kot vrstica na odprti kartici (ne nadomesti je); ena vrstica na naslov.
    private func dodajVrstico(_ p: SkenPrikaz) {
        guard var k = kartica else { return }
        let vrstica = p.podnaslov.isEmpty ? p.naslov : p.naslov + ": " + p.podnaslov
        if let i = k.vrstice.firstIndex(where: { $0.hasPrefix(p.naslov) }) { k.vrstice[i] = vrstica } else { k.vrstice.append(vrstica) }
        kartica = k
    }

    private func haptika(_ barva: SkenSodba.Barva) {
        let g = UINotificationFeedbackGenerator()
        switch barva {
        case .zeleno: g.notificationOccurred(.success)
        case .rdece: g.notificationOccurred(.error)
        case .rumeno: g.notificationOccurred(.warning)
        }
    }

    /// Seja kamere prekinjena / ozadje (A v3 #6): vse odlocene kode so odsotne; zelena in obvestili ugasnejo (rdeca in odlocitev vratarja ostaneta).
    private func prekinitevKamere() {
        prisotnost.prekinitev()
        if let k = kartica, k.prikaz.barva == .zeleno || k.prikaz.vrsta != .navadna { zapriKartico() }
    }

    private func zapriKartico() {
        skritje?.cancel()
        skritje = nil
        kartica = nil
    }

    /// En okvir kamere (vse kode v njem). Pravila so v SkenPrisotnost; tu samo izvedemo ukrep.
    private func obravnavaj(_ kode: [String]) {
        let koda = kode.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let zdaj = Date()
        // Ena koda naenkrat: med »Checking…« se nove kode ne obdelujejo (ne cakajo v vrsti); rumena kartica z »Let in« je odlocitev
        // vratarja, dokler je odprta, druge kode ne gredo skozi (A4); med listom, »Conflicts« in dialogom je odlocanje ustavljeno (S4).
        // Prisotnost se osvezuje VEDNO (zato `dovoli` in ne guard pred klicem): sicer bi prisotna koda izgledala odsotna.
        let dovoli = !obdelava && kartica?.prikaz.ponudiVstop != true && !pauzirano
        // Obvestila (vrnitve, TWICE, STILL IN FRAME) tecejo tudi med kartico »Let in«; med »Checking…« (obdelava), listom in dialogom ne:
        // vrnitev pocaka in se izvede takoj po odlocitvi (kartica obdelave bi jo prekrila, rezultat motorja pa bi jo prepisal).
        switch prisotnost.okvir(koda, zdaj: zdaj, dovoli: dovoli, obvestila: !pauzirano && !obdelava) {
        case .nic:
            return
        case .namig:
            // Zelena takoj ugasne; rumena »One ticket at a time« na mestu kartice. Prisotna rdeca in odlocitev vratarja ostaneta.
            guard kartica?.prikaz.vrsta != .enaVstopnica, kartica?.prikaz.barva != .rdece, kartica?.prikaz.ponudiVstop != true else { return }
            pokazi(SkenPrikaz.enaVstopnicaNaenkrat(), koda: nil)
        case let .pokazi(k, p, zavrnitev):
            if let z = zavrnitev {
                seja.zabeleziPonovitev(razlog: z.razlog, serial: z.serial, dogodekId: z.dogodekId, imetnik: z.imetnik, kdaj: z.kdaj)
            }
            // Med kartico »Let in« (odlocitev vratarja) in pod rdeco se obvestilo STILL IN FRAME ne izgubi: pokaze se kot vrstica na kartici
            // (rdeca nadomesti rdeco; med »Let in« so tudi rdece vrstice, da vratar ne izgubi gumba).
            if kartica?.prikaz.ponudiVstop == true || (p.vrsta != .navadna && kartica?.prikaz.barva == .rdece) {
                dodajVrstico(p)
            } else {
                pokazi(p, koda: k)
            }
            if p.vrsta == .navadna { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            napovejRezultat(p)
        case let .skeniraj(k):
            obdelava = true
            Task {
                defer { obdelava = false }
                let p = await seja.skeniraj(k)
                let ob = Date()
                switch p.barva {
                case .zeleno: prisotnost.zelena(k, zdaj: ob, imetnik: p.imetnik, serial: p.serial, dogodekId: p.dogodekId)
                case .rdece: prisotnost.rdecaOdlocitev(k, zdaj: ob, prikaz: p)
                case .rumeno: prisotnost.rumena(k, zdaj: ob)
                }
                // Rezultat motorja ne sme zamenjati rdece kartice, mlajse od 2 s (npr. vrnitev, ki je tekla tik pred koncem obdelave).
                if let t = kartica, t.prikaz.barva == .rdece, t.prikaz.vrsta == .navadna, Date().timeIntervalSince(t.ob) < SkenPrisotnost.blokada {
                    dodajVrstico(p)
                } else {
                    pokazi(p, koda: k)
                }
                haptika(p.barva)
                napovejRezultat(p)
            }
        }
    }

    /// Bralnik zaslona rezultat sken napove (haptika slepemu vratarju ne pove, ali je gost veljaven).
    /// Besedila so ista kot na kartici rezultata; vrstni red: naslov, podnaslov, opomba, VIP, guest list.
    /// Zamik 0,3 s: hkratna sprememba zaslona (kartica, zaprt dialog) premakne fokus VoiceOver, ki bi napoved sicer prekinil.
    private func napovejRezultat(_ p: SkenPrikaz) {
        let besedilo = [p.naslov, p.podnaslov, p.opomba ?? "", p.vip ?? "", p.guestList ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ". ")
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            AccessibilityNotification.Announcement(besedilo).post()
        }
    }
}

// MARK: - AVFoundation most

/// Kamera + branje QR. Vrne surovo vsebino kode; odlocanje je v strezniku.
/// `svetilka`: vklop/izklop svetilke. `zagon`: ob spremembi se seja zazene znova, ce ne tece (vrnitev v ospredje).
struct KameraQR: UIViewControllerRepresentable {
    var svetilka: Bool = false
    var zagon: Int = 0
    /// Vse kode QR v enem okvirju (ista koda dvakrat = dva elementa).
    var onPrekinitev: @MainActor () -> Void = {}
    let onKode: @MainActor ([String]) -> Void

    func makeUIViewController(context: Context) -> KameraQRController {
        let c = KameraQRController()
        c.onKode = onKode
        c.onPrekinitev = onPrekinitev
        c.zadnjiZagon = zagon
        c.nastaviSvetilko(svetilka)
        return c
    }

    func updateUIViewController(_ uiViewController: KameraQRController, context: Context) {
        uiViewController.onKode = onKode
        uiViewController.onPrekinitev = onPrekinitev
        uiViewController.nastaviSvetilko(svetilka)
        if uiViewController.zadnjiZagon != zagon {
            uiViewController.zadnjiZagon = zagon
            uiViewController.zazeni()
        }
    }
}

final class KameraQRController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onKode: (@MainActor ([String]) -> Void)?
    /// Seja kamere je bila prekinjena ali je padla (A v3 #6): vse odlocene kode so odsotne.
    var onPrekinitev: (@MainActor () -> Void)?
    var zadnjiZagon = 0
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var naprava: AVCaptureDevice?
    /// Zagon, ustavitev in svetilka zaporedno na eni vrsti (startRunning blokira; ne na glavni niti).
    private let vrsta = DispatchQueue(label: "si.outly.skener.kamera")
    /// Zaslon je viden, zato naj seja tece: po prekinitvi ali napaki jo zazenemo znova.
    private var najTece = false
    private var svetilka = false
    /// Zaporedne napake seje (ponovni zagon najvec 3-krat, da se ob trajni napaki ne vrtimo; ponastavi se ob uspesnem nadaljevanju).
    private var napakeZapored = 0
    private var opazovalci: [NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        naprava = device

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        najTece = true
        napakeZapored = 0
        opazuj()
        zazeni()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        najTece = false
        prenehajOpazovati()
        vrsta.async { [session, naprava] in
            KameraQRController.uporabiSvetilko(false, naprava)
            if session.isRunning { session.stopRunning() }
        }
    }

    /// Zazene sejo, ce je zaslon viden in seja ne tece, in znova nastavi svetilko (po prekinitvi je ugasnjena).
    func zazeni() {
        guard najTece else { return }
        let vklop = svetilka
        vrsta.async { [session, naprava] in
            if !session.isRunning { session.startRunning() }
            KameraQRController.uporabiSvetilko(vklop, naprava)
        }
    }

    func nastaviSvetilko(_ vklop: Bool) {
        guard vklop != svetilka else { return }
        svetilka = vklop
        guard najTece else { return }   // ob naslednjem zagonu
        vrsta.async { [naprava] in KameraQRController.uporabiSvetilko(vklop, naprava) }
    }

    /// Svetilka dela samo, ko seja tece; napako (npr. pregreta naprava) tiho spregledamo.
    nonisolated private static func uporabiSvetilko(_ vklop: Bool, _ naprava: AVCaptureDevice?) {
        guard let d = naprava, d.hasTorch else { return }
        if vklop && !d.isTorchAvailable { return }
        let nacin: AVCaptureDevice.TorchMode = vklop ? .on : .off
        guard d.torchMode != nacin else { return }
        do {
            try d.lockForConfiguration()
            d.torchMode = nacin
            d.unlockForConfiguration()
        } catch {}
    }

    // MARK: Prekinitve

    /// Klic, Control Center, druga aplikacija s kamero: seja se ustavi (wasInterrupted) in praviloma sama nadaljuje
    /// (interruptionEnded). Za vsak primer jo ob koncu prekinitve, po napaki seje in po resetu medijskih storitev zazenemo sami.
    private func opazuj() {
        guard opazovalci.isEmpty else { return }
        let nc = NotificationCenter.default
        opazovalci.append(nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onPrekinitev?() }
        })
        opazovalci.append(nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.onPrekinitev?()
                self?.napakeZapored = 0
                self?.zazeni()
            }
        })
        opazovalci.append(nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.onPrekinitev?()
                self?.poNapaki()
            }
        })
        opazovalci.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.poNapaki() }
        })
    }

    private func prenehajOpazovati() {
        for o in opazovalci { NotificationCenter.default.removeObserver(o) }
        opazovalci.removeAll()
    }

    /// Napaka seje (tudi AVError.mediaServicesWereReset): po kratkem premoru znova zazeni, najvec 3-krat zapored.
    private func poNapaki() {
        guard najTece, napakeZapored < 3 else { return }
        napakeZapored += 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self?.zazeni()
        }
    }

    // Zahteva protokola ni izolirana na glavno nit (UIViewController je @MainActor),
    // zato nonisolated + skok na MainActor za klic nazaj v SwiftUI.
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput,
                                    didOutput metadataObjects: [AVMetadataObject],
                                    from connection: AVCaptureConnection) {
        // VSE kode v okvirju (backend issue #444 A v2): dve razlicni = »One ticket at a time«, ista dvakrat = »SAME TICKET TWICE«.
        let kode = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject).flatMap { $0.type == .qr ? $0.stringValue : nil } }
            .filter { !$0.isEmpty }
        guard !kode.isEmpty else { return }
        Task { @MainActor in self.onKode?(kode) }
    }
}
