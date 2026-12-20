// GarageKit.swift — the Garage's design language.
//
// Idea: a workshop spec sheet. Numbers are set like a bike's data plate (monospaced, hairline
// dividers), each kind of thing has its own colour (papers, service, costs, gear), icons sit on
// tinted squircles instead of plain circles, and every input lives in the same calm, labelled box.
import SwiftUI

enum GK {
    static let radius: CGFloat = 22
    static let hairline = Color.white.opacity(0.07)
    static let fieldFill = Color.white.opacity(0.045)

    static func num(_ d: Double?) -> String {
        guard let d else { return "—" }
        return d == d.rounded() ? "\(Int(d))" : String(format: "%.1f", d)
    }
    /// Newer SF Symbols fall back to an older one on iOS versions that don't have them.
    static func sym(_ preferred: String, _ fallback: String) -> String {
        UIImage(systemName: preferred) != nil ? preferred : fallback
    }
    static func rupees(_ d: Double) -> String { "₹" + Int(d.rounded()).formatted() }
    static func date(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year()) }
    /// Accepts "13,5" as well as "13.5"; blank, zero or nonsense gives nil.
    static func parse(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "₹", with: "")
            .filter { $0.isNumber || $0 == "." }).flatMap { $0 > 0 ? $0 : nil }
    }

    // One colour per kind of thing, used everywhere it appears.
    // iOS system colours: solid tiles with white glyphs, like Settings.
    static let green = Color(hex: 0x30D158), orange = Color(hex: 0xFF9F0A), red = Color(hex: 0xFF453A)
    static let blue = Color(hex: 0x0A84FF), indigo = Color(hex: 0x5E5CE6), purple = Color(hex: 0xBF5AF2)
    static let teal = Color(hex: 0x30B0C7), pink = Color(hex: 0xFF375F), gray = Color(hex: 0x8E8E93), brown = Color(hex: 0xA2845E)

    static let papers = green
    static let service = orange
    static let costs = pink
    static let parts = purple
    static let gear = blue
    static let range = teal

    static func color(for doc: DocType) -> Color {
        switch doc {
        case .insurance: blue
        case .puc: green
        case .rc: orange
        case .licence: indigo
        default: gray
        }
    }

    static func hue(forCost category: String) -> Color {
        switch category {
        case "Fuel": red
        case "Service": orange
        case "Insurance": green
        case "Parts": blue
        case "Accessories": purple
        case "Tolls & parking": teal
        default: gray
        }
    }
    static func icon(forCost category: String) -> String {
        switch category {
        case "Fuel": "fuelpump.fill"
        case "Service": "wrench.and.screwdriver.fill"
        case "Insurance": "shield.lefthalf.filled"
        case "Parts": "gearshape.2.fill"
        case "Accessories": "puzzlepiece.extension.fill"
        case "Tolls & parking": sym("road.lanes", "car.fill")
        default: "ellipsis.circle.fill"
        }
    }
    static let costCategories = ["Fuel", "Service", "Insurance", "Parts", "Accessories", "Tolls & parking", "Other"]

    static func hue(for gear: GearType) -> Color {
        switch gear {
        case .helmet: red
        case .jacket: blue
        case .gloves: orange
        case .boots: brown
        case .pants: indigo
        case .suit: purple
        case .other: gray
        }
    }
    static func icon(for gear: GearType) -> String {
        switch gear {
        case .helmet: sym("helmet.fill", "circle.hexagongrid.fill")
        case .jacket: sym("jacket.fill", "tshirt.fill")
        case .gloves: "hand.raised.fill"
        case .boots: sym("shoe.2.fill", "shoeprints.fill")
        case .pants: "figure.walk"
        case .suit: "figure.stand"
        case .other: "bag.fill"
        }
    }
}

// MARK: - Surfaces

extension View {
    /// The Garage card: flat dark surface with a hairline edge. `tint` is accepted but unused.
    func gkCard(radius: CGFloat = GK.radius, tint: Color? = nil) -> some View {
        background(CV.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(GK.hairline, lineWidth: 1))
    }
}

/// SF Symbol on a solid colour tile, the way iOS Settings draws them.
struct GKIcon: View {
    let symbol: String
    var hue: Color = GK.gray
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.47, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(hue, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Small caps section label with an optional action on the right.
struct GKSectionHeader: View {
    let title: String
    var action: (String, () -> Void)? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased()).cvText(11, .bold, color: CV.muted, tracking: 1.4, inter: true)
            Spacer()
            if let action {
                Button(action: action.1) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                        Text(action.0).cvText(13, .semibold, inter: true)
                    }
                    .foregroundStyle(CV.text)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(PressScale())
            }
        }
        .padding(.horizontal, 4)
    }
}

/// A status pill: coloured dot-free text on a tinted capsule.
struct GKPill: View {
    let text: String
    var hue: Color
    var body: some View {
        Text(text).cvText(11, .bold, color: hue, tracking: 0.2, inter: true)
            .padding(.horizontal, 9).frame(height: 22)
            .background(hue.opacity(0.15), in: Capsule())
    }
}

/// One line of a spec sheet: label left, monospaced figure right.
struct GKSpecRow: View {
    let label: String
    let value: String
    var unit: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).cvText(14, color: CV.muted, inter: true)
            Spacer(minLength: 12)
            Text(value).cvText(15, .semibold, mono: true).monospacedDigit()
            if let unit { Text(unit).cvText(12, .medium, color: CV.muted, inter: true) }
        }
        .frame(minHeight: 40)
    }
}

/// An Indian high-security number plate: white plate, black border, blue IND strip.
struct PlateView: View {
    let text: String
    var compact = false
    var body: some View {
        let h: CGFloat = compact ? 30 : 40
        HStack(spacing: 0) {
            VStack(spacing: 1) {
                Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1).frame(width: h * 0.26, height: h * 0.26)
                Text("IND").font(.system(size: h * 0.2, weight: .heavy)).foregroundStyle(.white)
            }
            .frame(width: h * 0.62, height: h)
            .background(Color(hex: 0x1F4FB6))
            Text(PlateView.format(text))
                .font(.system(size: h * 0.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, h * 0.3)
        }
        .frame(height: h)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: h * 0.16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: h * 0.16, style: .continuous).strokeBorder(.black, lineWidth: compact ? 1.5 : 2))
        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
        .accessibilityLabel("Registration \(text)")
    }

    /// "ka01ek1500" → "KA 01 EK 1500"
    static func format(_ raw: String) -> String {
        let s = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        guard s.count >= 6 else { return raw.uppercased() }
        var parts: [String] = []; var cur = ""; var lastIsDigit: Bool?
        for ch in s {
            let d = ch.isNumber
            if let l = lastIsDigit, l != d { parts.append(cur); cur = "" }
            cur.append(ch); lastIsDigit = d
        }
        parts.append(cur)
        return parts.joined(separator: " ")
    }
}

// MARK: - Forms

/// Sheet scaffold: close button, centred title, scrolling form, and a pinned primary button.
struct GKSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String? = nil
    var icon: String
    var hue: Color
    var primary: String
    var canSave: Bool = true
    var onSave: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .top) {
            CV.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 14) {
                        GKIcon(symbol: icon, hue: hue, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).cvText(22, .bold, tracking: -0.4, inter: true)
                            if let subtitle { Text(subtitle).cvText(13, color: CV.muted, inter: true) }
                        }
                    }
                    .padding(.top, 6)
                    content
                }
                .padding(.horizontal, 20).padding(.top, 58).padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(CV.text)
                        .frame(width: 36, height: 36).background(Color.white.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 14)
        }
        .safeAreaInset(edge: .bottom) {
            Button { onSave(); dismiss() } label: {
                Text(primary).cvText(16, .bold, color: CV.onAccent, inter: true)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(canSave ? CV.accent : CV.accent.opacity(0.25), in: Capsule())
            }
            .buttonStyle(PressScale()).disabled(!canSave)
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 6)
            .background(CV.bg.ignoresSafeArea())
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
    }
}

/// Labelled text box. The label sits inside the box, a unit can sit on the right, and the edge lights up while typing.
struct GKField: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var icon: String? = nil
    var unit: String? = nil
    var keyboard: UIKeyboardType = .default
    var caps: TextInputAutocapitalization = .sentences
    var mono = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(focused ? CV.text : CV.muted).frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label).cvText(11, .semibold, color: focused ? CV.text.opacity(0.8) : CV.muted, tracking: 0.3, inter: true)
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(CV.text.opacity(0.22)))
                    .keyboardType(keyboard).textInputAutocapitalization(caps).autocorrectionDisabled(mono || keyboard != .default)
                    .focused($focused)
                    .font(mono ? .system(size: 17, weight: .semibold, design: .monospaced) : .system(size: 17, weight: .medium))
                    .foregroundStyle(CV.text).tint(CV.text)
            }
            if let unit {
                Text(unit).cvText(13, .semibold, color: CV.muted, inter: true)
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 64)
        .background(GK.fieldFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(focused ? Color.white.opacity(0.45) : GK.hairline, lineWidth: focused ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Big centred money input, for the one number a form is really about.
struct GKAmountField: View {
    @Binding var text: String
    var hue: Color
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 6) {
            Text("AMOUNT").cvText(11, .bold, color: CV.muted, tracking: 1.4, inter: true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("₹").font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(CV.muted)
                TextField("", text: $text, prompt: Text("0").foregroundColor(CV.text.opacity(0.2)))
                    .keyboardType(.decimalPad).focused($focused)
                    .font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(CV.text).tint(hue).fixedSize()
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 20)
        .background(GK.fieldFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(focused ? hue.opacity(0.7) : GK.hairline, lineWidth: focused ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { if text.isEmpty { focused = true } }
    }
}

/// A wrap of choice chips with optional icons.
struct GKChips<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String
    var icon: ((T) -> String)? = nil
    var hue: (T) -> Color = { _ in .white }

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { withAnimation(.snappy(duration: 0.2)) { selection = o } } label: {
                    HStack(spacing: 6) {
                        if let icon { Image(systemName: icon(o)).font(.system(size: 12, weight: .semibold)) }
                        Text(label(o)).cvText(14, .semibold, color: on ? CV.onAccent : CV.text.opacity(0.85), inter: true)
                    }
                    .foregroundStyle(on ? CV.onAccent : hue(o))
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(GK.fieldFill), in: Capsule())
                    .overlay(Capsule().strokeBorder(on ? Color.clear : GK.hairline, lineWidth: 1))
                }
                .buttonStyle(PressScale())
            }
        }
    }
}

/// Date picker row in the field style.
struct GKDateRow: View {
    let label: String
    var icon: String = "calendar"
    @Binding var date: Date
    var range: ClosedRange<Date>? = nil
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(CV.muted).frame(width: 20)
            Text(label).cvText(15, .medium, inter: true)
            Spacer()
            Group {
                if let range { DatePicker("", selection: $date, in: range, displayedComponents: .date) }
                else { DatePicker("", selection: $date, displayedComponents: .date) }
            }
            .labelsHidden().tint(CV.text).colorScheme(.dark)
        }
        .padding(.horizontal, 16).frame(minHeight: 60)
        .background(GK.fieldFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(GK.hairline, lineWidth: 1))
    }
}

/// Switch row with an icon and a one-line explanation.
struct GKToggleRow: View {
    let icon: String
    var hue: Color = .white
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 12) {
            GKIcon(symbol: icon, hue: hue, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).cvText(15, .semibold, inter: true)
                if let subtitle { Text(subtitle).cvText(12, color: CV.muted, inter: true) }
            }
            Spacer()
            Toggle("", isOn: $isOn.animation(.snappy(duration: 0.25))).labelsHidden().tint(CV.success)
        }
        .padding(.horizontal, 14).frame(minHeight: 64)
        .background(GK.fieldFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(GK.hairline, lineWidth: 1))
    }
}

/// − value + stepper in the field style.
struct GKStepperRow: View {
    let label: String
    @Binding var value: Int
    var range: ClosedRange<Int> = 1...20
    var body: some View {
        HStack {
            Text(label).cvText(15, .medium, inter: true)
            Spacer()
            HStack(spacing: 0) {
                step("minus", value > range.lowerBound) { value -= 1 }
                Text("\(value)").cvText(17, .bold, mono: true).frame(minWidth: 36)
                step("plus", value < range.upperBound) { value += 1 }
            }
            .background(Color.white.opacity(0.06), in: Capsule())
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(minHeight: 60)
        .background(GK.fieldFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(GK.hairline, lineWidth: 1))
    }
    private func step(_ s: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: s).font(.system(size: 13, weight: .bold)).foregroundStyle(on ? CV.text : CV.muted.opacity(0.4))
                .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain).disabled(!on)
    }
}
