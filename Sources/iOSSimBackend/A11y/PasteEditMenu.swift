// SPDX-License-Identifier: Apache-2.0
import Foundation
import SimUseCore

/// Match only native menu subtrees, not app controls with the same label.
/// Modal menus require verified provenance and an app-control baseline.
/// Work records: docs/ai/011-device-hub-paste/006-modal-menu-provenance.md
/// and 007-web-fields.md.
enum PasteEditMenu {
    struct Item: Equatable {
        let label: String
        let frame: CGRect
        let identifier: String?

        init(label: String, frame: CGRect, identifier: String? = nil) {
            self.label = label
            self.frame = frame
            self.identifier = identifier
        }

        func isPreexisting(in baseline: [Item]) -> Bool {
            baseline.contains { previous in
                if let identifier, !identifier.isEmpty, let oldIdentifier = previous.identifier, !oldIdentifier.isEmpty {
                    return identifier == oldIdentifier
                }
                return self == previous
            }
        }
    }

    private struct ModalMenu {
        let frame: CGRect
        let groups: [AccessibilityElement]
        /// The actions when the tree has no group around them.
        let ungrouped: [AccessibilityElement]
        /// Buttons with an identifier next to them: never actions, but they can be rows of the menu.
        let identifiedRows: [CGRect]
        let verifiedBackdrop: Bool
        let exposesEditor: Bool
    }

    private enum Presentation {
        case absent
        case typed
        case modal(ModalMenu)
        case callout([AccessibilityElement])
        case ambiguous
    }

    struct Readiness {
        private var previous: [Item] = []
        private var stableSince: ContinuousClock.Instant?

        mutating func observe(_ items: [Item], at now: ContinuousClock.Instant, selectAllMustDisappear: Bool) -> Bool {
            let ready = items.contains { pasteLabels.contains($0.label) }
                && (!selectAllMustDisappear || !items.contains { selectAllLabels.contains($0.label) })
            guard ready else {
                previous = []
                stableSince = nil
                return false
            }
            if items != previous { stableSince = now }
            previous = items
            // UIKit publishes final AX geometry before its context menu
            // accepts touches. Two adjacent snapshots are not sufficient.
            return stableSince.map { $0.duration(to: now) >= .seconds(1) } ?? false
        }
    }

    // UIKitCore Localizable.strings (iOS 18.6, 26.5 and 27.x), plus older
    // observed variants. Keep exact labels; a fuzzy match can tap app content.
    static let pasteLabels: Set<String> = [
        "Paste", "粘贴", "貼上", "ペースト", "붙여넣기", "Einsetzen", "Coller", "Pegar", "Incolla",
        "لصق", "Постави", "পেস্ট", "Enganxa", "Vložit", "Sæt ind", "Επικόλληση", "Sijoita",
        "પેસ્ટ કરો", "הדבקה", "पेस्ट", "Zalijepi", "Beillesztés", "Tempel", "Қою", "ಪೇಸ್ಟ್",
        "Įklijuoti", "പേസ്റ്റ്", "पेस्ट करा", "Tampal", "Plak", "Lim inn", "ପେଷ୍ଟ୍ କରନ୍ତୁ", "ਪੇਸਟ",
        "Wklej", "Colar", "Lipiți", "Вставить", "Vložiť", "Prilepi", "Klistra in", "ஒட்டு",
        "పేస్ట్", "วาง", "Yapıştır", "Вставити", "پیسٹ کریں", "Dán",
    ]
    static let selectAllLabels: Set<String> = [
        "Select All", "全选", "全選", "すべて選択", "すべてを選択", "전체 선택", "Alles", "Alles auswählen",
        "Tout sélectionner", "Seleccionar todo", "Selec. todo", "Seleziona tutto", "تحديد الكل",
        "Избери всичко", "সবকটি বেছে নিন", "Selecciona‑ho tot", "Vybrat vše", "Vælg alt", "Επιλογή όλων",
        "Valitse kaikki", "તમામ સિલેક્ટ કરો", "בחירת הכול", "सभी चुनें", "Odaberi sve",
        "Az összes kijelölése", "Pilih Semua", "Барлығын таңдау", "ಎಲ್ಲವನ್ನೂ ಆಯ್ಕೆಮಾಡಿ", "Pasirinkti viską",
        "എല്ലാം സെലക്റ്റ് ചെയ്യൂ", "सर्व सिलेक्ट करा", "Selecteer alles", "Marker alt", "ସବୁ ଚୟନ କରନ୍ତୁ",
        "ਸਭ ਚੁਣੋ", "Zaznacz wszystko", "Selecionar Tudo", "Selecionar tudo", "Selectați tot", "Выбрать все",
        "Vybrať všetko", "Izberi vse", "Markera allt", "அனைத்தையும் தேர்ந்தெடு", "అన్నింటినీ ఎంచుకోండి",
        "เลือกทั้งหมด", "Tümünü Seç", "Вибрати все", "سبھی کو منتخب کریں", "Chọn tất cả",
    ]

    // UIKit.axbundle Accessibility.strings, context.menu.dismiss (iOS 18/26/27).
    private static let dismissalLabels: Set<String> = [
        "Atmesti konteksto meniu", "Avfärda kontextmeny", "Bağlamsal menüyü kapat", "Bỏ qua menu ngữ cảnh",
        "Cerrar menú contextual", "Cerrar menú de contexto", "Chiudi menu contestuale", "Descartar menu contextual",
        "Dismiss context menu", "Fechar menu contextual", "Fermer le menu contextuel", "Kontextmenü schließen",
        "Környezetfüggő menü bezárása", "Loại bỏ menu ngữ cảnh", "Luk genvejsmenu", "Lukk kontekstmeny",
        "Odbaci kontekstni izbornik", "Opusti kontekstni meni", "Sluit contextmenu", "Sulje kontekstivalikko",
        "Tanca el menú contextual", "Tutup menu konteks", "Zamknij menu kontekstowe", "Zatvoriť kontextové menu",
        "Zavřít kontextovou nabídku", "Închideți meniul contextual", "Απόρριψη θεματικού μενού",
        "Закрыть контекстное меню", "Затвори контекстно меню", "Контекстік мәзірді жабу", "Прибрати контекстне меню",
        "סגירת התפריט ההקשרי", "استبعاد قائمة السياق", "سیاق و سباق کا مینو بر طرف کریں",
        "प्रासंगिक मेनू को ख़ारिज करें", "प्रासंगिक मेन्यू को ख़ारिज करें", "संदर्भ मेन्यू डिस्मिस करा",
        "প্রসঙ্গ মেনু খারিজ করুন", "ਸੰਦਰਭ ਮੈਨਿਊ ਨੂੰ ਖ਼ਾਰਜ ਕਰੋ", "સંદર્ભ મેન્યૂ ડિસમિસ કરો",
        "ପ୍ରସଙ୍ଗ ମେନ୍ୟୁ ଖାରଜ କରନ୍ତୁ", "ପ୍ରସଙ୍ଗ ମେନ୍ୟୂ ଖାରଜ କରନ୍ତୁ", "சூழல் மெனுவை மூடுக",
        "కాంటెక్స్ట్ మెన్యూని విస్మరించండి", "ಸಂದರ್ಭದ ಮೆನುವನ್ನು ವಜಾಗೊಳಿಸಿ", "കോൺടെക്സ്റ്റ് മെനു നിരാകരിക്കൂ",
        "ปิดทิ้งเมนูตามบริบท", "コンテクストメニューを閉じる", "关闭关联菜单", "關閉特色選單", "빠른 메뉴 닫기",
    ]

    private static let editingLabels = pasteLabels.union(selectAllLabels).union([
        "Ausschneiden", "Copia", "Copiar", "Copiați", "Copier", "Copy",
        "Cortar", "Couper", "Cut", "Cắt", "Izreži", "Iškirpti",
        "Kes", "Kivágás", "Klip", "Klipp ut", "Knip", "Kopieer",
        "Kopier", "Kopiera", "Kopieren", "Kopijuoti", "Kopioi", "Kopiraj",
        "Kopiuj", "Kopyala", "Kopírovat", "Kopírovať", "Leikkaa", "Másolás",
        "Potong", "Retalla", "Salin", "Sao chép", "Taglia", "Tăiați",
        "Vyjmout", "Vystrihnúť", "Wytnij", "Zkopírovat", "Αντιγραφή", "Αποκοπή",
        "Вирізати", "Вырезать", "Изрежи", "Кесу", "Копирай", "Көшіру",
        "Скопировать", "Скопіювати", "גזירה", "העתקה", "قص", "نسخ",
        "کاپی", "کٹ", "कट", "कट करा", "कॉपी", "कॉपी करा",
        "কপি", "কাট করুন", "ਕਾਪੀ", "ਕੱਟ", "કટ કરો", "કૉપિ કરો",
        "କଟ୍ କରନ୍ତୁ", "କପି କରନ୍ତୁ", "நகலெடு", "வெட்டு", "కట్", "కాపీ",
        "ಕಟ್", "ಕಾಪಿ", "കട്ട്", "കോപ്പി", "คัดลอก", "ตัด",
        "カット", "コピー", "剪下", "剪切", "拷貝", "拷贝", "複製", "복사하기", "오려두기",
    ])

    static func validateReplacement(selectAll: Item?, emptyTargetConfirmed: Bool) throws {
        guard selectAll != nil || emptyTargetConfirmed else {
            throw CLIError(errorDescription: "Cannot replace: Select All is unavailable and the focused field is not confirmed empty. No paste action was sent.")
        }
    }

    static func emptyEditingTargetConfirmed(in roots: [AccessibilityElement]) -> Bool {
        let editing = editingTargets(in: roots)
        guard editing.count == 1, let target = editing.first,
              target.enabled != false, target.type != "SecureTextField",
              target.traits?.contains("SecureTextField") != true else { return false }
        // Nil, placeholders and normalized whitespace are not proof of emptiness.
        return target.AXValue == ""
    }

    @MainActor
    static func prepare(
        fetch: () async throws -> [AccessibilityElement],
        dismiss: ([AccessibilityElement]) async throws -> Void,
        timeout: Double,
        now: () -> ContinuousClock.Instant = { .now },
        sleep: () async throws -> Void = { try await HostWait.poll(for: .milliseconds(120)) }
    ) async throws -> [AccessibilityElement] {
        let before = try await fetch()
        try validatePresentation(in: before)
        guard isPresented(in: before) else { return before }
        try await dismiss(before)
        let deadline = now().advanced(by: .seconds(timeout))
        var absentSince: ContinuousClock.Instant?
        while now() < deadline {
            let roots = try await fetch()
            if isPresented(in: roots) {
                absentSince = nil
            } else {
                if let absentSince, absentSince.duration(to: now()) >= .milliseconds(300) { return roots }
                if absentSince == nil { absentSince = now() }
            }
            try await sleep()
        }
        throw CLIError(errorDescription: "The existing edit menu did not close. No paste action was sent.")
    }

    static func items(in roots: [AccessibilityElement]) -> [Item] {
        roots.flatMap { $0.flattened() }.compactMap(item(of:))
    }

    private static func item(of element: AccessibilityElement) -> Item? {
        guard element.enabled != false,
              let type = element.type, ["Button", "MenuItem", "StaticText"].contains(type),
              let label = element.normalizedLabel, let frame = element.frame,
              frame.width > 0, frame.height > 0 else { return nil }
        return Item(label: label, frame: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height), identifier: element.normalizedUniqueId)
    }

    /// The actions of a menu without a group, after the baseline. The tree
    /// does not say which buttons belong to the menu, so they must have the
    /// shape of one menu: rows of buttons side by side, one row below the
    /// other, and Paste and Select All there one time at most. Without that,
    /// no button is an action.
    private static func ungroupedActionItems(_ menu: ModalMenu, excluding baseline: [Item]) -> [Item] {
        let items = menu.ungrouped.compactMap(item(of:)).filter { !$0.isPreexisting(in: baseline) }
        guard items.filter({ pasteLabels.contains($0.label) }).count <= 1,
              items.filter({ selectAllLabels.contains($0.label) }).count <= 1 else { return [] }
        var rows: [CGRect] = []
        for (_, row) in Dictionary(grouping: items.map(\.frame), by: { $0.minY.rounded() }).sorted(by: { $0.key < $1.key }) {
            let tiles = row.sorted { $0.minX < $1.minX }
            // The buttons of one row touch each other.
            for (left, right) in zip(tiles, tiles.dropFirst()) {
                let gap = right.minX - left.maxX
                guard gap >= -1, gap <= 8 else { return [] }
            }
            rows.append(tiles.reduce(CGRect.null) { $0.union($1) })
        }
        guard let widest = rows.map(\.width).max() else { return [] }
        let shared = rows.reduce((min: -CGFloat.infinity, max: CGFloat.infinity)) { (max($0.min, $1.minX), min($0.max, $1.maxX)) }
        guard shared.max - shared.min >= widest / 2 else { return [] }
        func follows(_ lower: CGRect, _ upper: CGRect) -> Bool {
            let gap = lower.minY - upper.maxY
            return gap >= -1 && gap <= 32
        }
        // A row with an identifier, as "Search Web" has, is not an action, but
        // it is a row of the menu: only such a row explains a larger gap.
        let fillers = menu.identifiedRows.filter { min($0.maxX, shared.max) - max($0.minX, shared.min) >= widest / 2 }
        for (upper, lower) in zip(rows, rows.dropFirst()) {
            var last = upper
            while !follows(lower, last) {
                // Each step must go down, or a row that does not close the gap is chosen again and again.
                guard let next = fillers.filter({ follows($0, last) && $0.maxY > last.maxY && $0.maxY <= lower.minY + 1 })
                    .max(by: { $0.maxY < $1.maxY }) else { return [] }
                last = next
            }
        }
        return items
    }

    static func actionItems(in roots: [AccessibilityElement], excluding baseline: [Item], web: Bool = false) -> [Item] {
        // Older trees expose Menu/MenuItem. Anonymous UIKit modal buttons need
        // verified dismissal provenance as well as the pre-invocation baseline.
        func menuRoots(in elements: [AccessibilityElement]) -> [AccessibilityElement] {
            elements.flatMap { element in
                if element.type == "Menu" || element.type == "MenuItem" { return [element] }
                return menuRoots(in: element.children ?? [])
            }
        }
        let menus = menuRoots(in: roots)
        let candidates: [Item]
        if !menus.isEmpty {
            candidates = items(in: menus)
        } else {
            switch presentation(in: roots, web: web) {
            case .modal(let menu):
                if menu.groups.isEmpty { return ungroupedActionItems(menu, excluding: baseline) }
                candidates = items(in: menu.groups)
            case .callout(let actions): candidates = items(in: actions)
            case .absent, .typed, .ambiguous: candidates = []
            }
        }
        return candidates.filter { !$0.isPreexisting(in: baseline) }
    }

    static func item(labels: Set<String>, in roots: [AccessibilityElement], excluding baseline: [Item], web: Bool = false) -> Item? {
        actionItems(in: roots, excluding: baseline, web: web).first { labels.contains($0.label) }
    }

    /// `web` also accepts the callout of a web field. Native fields can show
    /// the same callout, but there the Application key opens the edit menu.
    static func isPresented(in roots: [AccessibilityElement], web: Bool = false) -> Bool {
        if case .absent = presentation(in: roots, web: web) { return false }
        return true
    }

    /// The controls that were there before the menu, without the actions of a
    /// menu that is already open.
    static func baseline(in roots: [AccessibilityElement], web: Bool = false) -> [Item] {
        let actions = isPresented(in: roots, web: web) ? actionItems(in: roots, excluding: [], web: web) : []
        return items(in: roots).filter { !actions.contains($0) }
    }

    static func validatePresentation(in roots: [AccessibilityElement], web: Bool = false) throws {
        if case .ambiguous = presentation(in: roots, web: web) {
            throw CLIError(errorDescription: "Cannot identify a unique native edit menu. No paste action was sent. Close the menu, focus the field and open its native edit menu before retrying.")
        }
    }

    static func dismissalTarget(in roots: [AccessibilityElement]) -> Item? {
        guard case .modal(let menu) = presentation(in: roots) else { return nil }
        let screen = menu.frame
        let controls = roots.flatMap { $0.flattened() }.compactMap { element -> CGRect? in
            guard ["Button", "MenuItem", "StaticText", "TextField", "TextArea", "SecureTextField"].contains(element.type ?? ""),
                  let frame = element.frame else { return nil }
            let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            return rect == screen ? nil : rect
        }
        let points = [
            CGPoint(x: screen.minX + 8, y: screen.midY),
            CGPoint(x: screen.maxX - 8, y: screen.midY),
            CGPoint(x: screen.midX, y: screen.midY),
            CGPoint(x: screen.midX, y: screen.minY + screen.height / 4),
        ]
        guard let point = points.first(where: { point in
            screen.contains(point) && !controls.contains { $0.insetBy(dx: -4, dy: -4).contains(point) }
        }) else { return nil }
        return Item(label: "Dismiss edit menu", frame: CGRect(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1))
    }

    /// The items of each non-modal bar that a long press opens, for example in
    /// a web field. UIKit gives each item the MenuItem trait. Web content can
    /// ask for the same role, but its elements also have the WebContent trait.
    private static func callouts(in elements: [AccessibilityElement]) -> [[AccessibilityElement]] {
        func isAction(_ element: AccessibilityElement) -> Bool {
            element.traits?.contains("MenuItem") == true && element.traits?.contains("WebContent") != true
        }
        let bars = elements.flatMap { element -> [[AccessibilityElement]] in
            let children = element.children ?? []
            switch element.type {
            case "Group":
                guard element.normalizedUniqueId?.isEmpty != false, element.normalizedLabel?.isEmpty != false,
                      children.allSatisfy(isAction) else { return [] }
                return [children]
            case "Application", "Window":
                // iOS 27 has no group around the items. The items of one bar
                // are in one row, so another row is another bar.
                return Array(Dictionary(grouping: children.filter { isAction($0) && $0.frame != nil }) {
                    $0.frame?.y.rounded()
                }.values)
            default:
                return []
            }
        }
        return bars.filter { items(in: $0).contains { editingLabels.contains($0.label) } }
    }

    /// Points just below and above an open callout, where its field is.
    static func pointsBesideCallout(in roots: [AccessibilityElement]) -> [CGPoint] {
        guard case .callout(let actions) = presentation(in: roots, web: true) else { return [] }
        let bar = items(in: actions).reduce(CGRect.null) { $0.union($1.frame) }
        return [bar.maxY + 22, bar.minY - 22].flatMap { y in
            [0.5, 0.15, 0.85].map { CGPoint(x: bar.minX + bar.width * $0, y: y) }
        }
    }

    /// The focused field of a web page. It ignores the Application key, so
    /// only a touch can open its edit menu.
    static func focusedWebField(in roots: [AccessibilityElement]) -> CGRect? {
        let fields = editingTargets(in: roots).filter { $0.traits?.contains("WebContent") == true }
        guard fields.count == 1, let frame = fields.first?.frame, frame.width > 0, frame.height > 0 else { return nil }
        return CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
    }

    static func resolvedWebFrame(in roots: [AccessibilityElement]) throws -> CGRect? {
        if let frame = focusedWebField(in: roots) { return frame }
        // A missing frame does not make an editing web field a native field.
        if editingTargets(in: roots).contains(where: { $0.traits?.contains("WebContent") == true }) {
            throw CLIError(errorDescription: "Could not verify the position of the focused web field. No paste action was sent. Check the field and its position before trying again.")
        }
        return nil
    }

    @MainActor
    static func resolveWebField(
        in roots: [AccessibilityElement],
        fetch: (AccessibilityPoint?) async throws -> [AccessibilityElement]
    ) async throws -> (frame: CGRect, isEmpty: Bool)? {
        // A point hit must not override a field that failed verification.
        if let frame = try resolvedWebFrame(in: roots) {
            return (frame, emptyEditingTargetConfirmed(in: roots))
        }

        // A callout can hide the field from the tree but not from a point query.
        for point in pointsBesideCallout(in: try await fetch(nil)) {
            try Task.checkCancellation()
            guard let hit = try? await fetch(AccessibilityPoint(x: point.x, y: point.y)),
                  let frame = focusedWebField(in: hit) else { continue }
            return (frame, emptyEditingTargetConfirmed(in: hit))
        }
        return nil
    }

    /// Where to touch the focused web field. When a press on an explicit
    /// target leaves the focus in a field somewhere else, that field can be
    /// the wrong one, so it must not get another touch.
    static func touchPoint(in field: CGRect, pressed: CGPoint?) throws -> CGPoint {
        guard let pressed else { return CGPoint(x: field.midX, y: field.midY) }
        guard field.contains(pressed) else {
            throw CLIError(errorDescription: "After the press, the focused web field is not at the target point. The press missed the field, or the keyboard moved the page. No paste action was sent. Run `ui` again and retry with the current position.")
        }
        return pressed
    }

    static func hasEditingTarget(in roots: [AccessibilityElement]) -> Bool {
        !editingTargets(in: roots).isEmpty
    }

    private static func editingTargets(in roots: [AccessibilityElement]) -> [AccessibilityElement] {
        roots.flatMap { $0.flattened() }.filter {
            $0.traits?.contains("IsEditing") == true && $0.traits?.contains("TextEntry") == true
        }
    }

    private static func modalActionGroups(in roots: [AccessibilityElement]) -> [AccessibilityElement] {
        // These are candidates only. The sibling dismissal control and modal
        // context below establish provenance, not the editing labels alone.
        roots.filter { element in
            guard element.type == "Group", element.normalizedUniqueId?.isEmpty != false,
                  element.normalizedLabel?.isEmpty != false,
                  let children = element.children, !children.isEmpty else { return false }
            return children.allSatisfy {
                guard ["Button", "MenuItem", "StaticText"].contains($0.type ?? "") else { return false }
                let isEditAction = pasteLabels.contains($0.normalizedLabel ?? "") || selectAllLabels.contains($0.normalizedLabel ?? "")
                return !isEditAction || $0.normalizedUniqueId?.isEmpty != false
            } && items(in: children.filter { $0.type != "StaticText" }).contains {
                editingLabels.contains($0.label) && $0.identifier?.isEmpty != false
            }
        }
    }

    /// The actions of a modal menu that has no group around them: on a Mac
    /// with macOS 27.2 the buttons of the menu are children of the
    /// application, next to the backdrop and the keys of the keyboard. Only a
    /// verified native backdrop makes them a menu, and the baseline still
    /// removes a control of the app with the same label.
    private static func ungroupedModalActions(
        in children: [AccessibilityElement], screen: AccessibilityElement.Frame, identified: Bool = false
    ) -> [AccessibilityElement] {
        let bounds = CGRect(x: screen.x, y: screen.y, width: screen.width, height: screen.height)
        let actions = children.filter { element in
            // A button with children is not an action: a child could bring a label that these checks never see.
            guard ["Button", "MenuItem"].contains(element.type ?? ""), element.enabled != false,
                  element.children?.isEmpty != false,
                  (element.normalizedUniqueId?.isEmpty == false) == identified,
                  element.traits?.contains("KeyboardKey") != true,
                  let frame = element.frame, frame.width > 0, frame.height > 0 else { return false }
            let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            return rect != bounds && bounds.contains(rect)
        }
        if identified { return actions }
        return actions.compactMap(item(of:)).contains { editingLabels.contains($0.label) } ? actions : []
    }

    private static func presentation(in roots: [AccessibilityElement], web: Bool = false) -> Presentation {
        let flat = roots.flatMap { $0.flattened() }
        if flat.contains(where: { $0.type == "Menu" || $0.type == "MenuItem" }) { return .typed }
        var candidates: [ModalMenu] = []
        for container in flat {
            guard container.type == "Application" || container.type == "Window",
                  let screen = container.frame, screen.width > 0, screen.height > 0 else { continue }
            let children = container.children ?? []
            let groups = modalActionGroups(in: children)
            let backdrops = children.filter { element in
                guard element.type == "Button", element.enabled != false,
                      element.normalizedUniqueId?.isEmpty != false,
                      let frame = element.frame else { return false }
                return frame.x == screen.x && frame.y == screen.y && frame.width == screen.width && frame.height == screen.height
            }
            let nativeBackdrops = backdrops.filter { dismissalLabels.contains($0.normalizedLabel ?? "") }
            guard !backdrops.isEmpty, !groups.isEmpty || !nativeBackdrops.isEmpty else { continue }
            let exposesEditor = children.flatMap { $0.flattened() }.contains {
                ["TextField", "TextArea", "SecureTextField"].contains($0.type ?? "") || $0.traits?.contains("TextEntry") == true
            }
            // UIKit's modal tree hides the app editor. A visible editor and
            // an ordinary background button belong to the app baseline.
            if exposesEditor && nativeBackdrops.isEmpty { continue }
            candidates.append(ModalMenu(
                frame: CGRect(x: screen.x, y: screen.y, width: screen.width, height: screen.height),
                groups: groups,
                ungrouped: groups.isEmpty ? ungroupedModalActions(in: children, screen: screen) : [],
                identifiedRows: groups.isEmpty ? ungroupedModalActions(in: children, screen: screen, identified: true).compactMap {
                    $0.frame.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
                } : [],
                verifiedBackdrop: backdrops.count == 1 && nativeBackdrops.count == 1,
                exposesEditor: exposesEditor
            ))
        }
        guard !candidates.isEmpty else {
            let callouts = web ? callouts(in: flat) : []
            // Two callouts can belong to different fields.
            return callouts.isEmpty ? .absent : callouts.count == 1 ? .callout(callouts[0]) : .ambiguous
        }
        guard candidates.count == 1, let menu = candidates.first,
              menu.verifiedBackdrop, !menu.exposesEditor,
              menu.groups.count == 1 || (menu.groups.isEmpty && !menu.ungrouped.isEmpty),
              modalActionGroups(in: roots).isEmpty else { return .ambiguous }
        return .modal(menu)
    }
}
