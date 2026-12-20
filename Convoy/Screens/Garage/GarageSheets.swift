// GarageSheets.swift — every Garage form, built from GarageKit so they all feel the same:
// a tinted header icon, labelled boxes with units, quick-pick chips, and one pinned save button.
import SwiftUI

// MARK: - Edit bike

struct EditBikeDetailsSheet: View {
    var bike: GarageBike
    var onSave: (GarageBike) -> Void
    var onDelete: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var nick: String
    @State private var reg: String
    @State private var odo: String
    @State private var cc: String
    @State private var bhp: String
    @State private var nm: String
    @State private var kg: String
    @State private var tank: String
    @State private var kmpl: String
    @State private var confirmDelete = false

    init(bike: GarageBike, onSave: @escaping (GarageBike) -> Void, onDelete: @escaping () -> Void = {}) {
        self.bike = bike; self.onSave = onSave; self.onDelete = onDelete
        func n(_ d: Double?) -> String { d.map(GK.num) ?? "" }
        _nick = State(initialValue: bike.nickname ?? "")
        _reg = State(initialValue: bike.regNumber ?? "")
        _odo = State(initialValue: bike.odometer.map { "\($0)" } ?? "")
        _cc = State(initialValue: bike.engineCC.map { "\($0)" } ?? "")
        _bhp = State(initialValue: n(bike.powerBHP))
        _nm = State(initialValue: n(bike.torqueNM))
        _kg = State(initialValue: bike.weightKG.map { "\($0)" } ?? "")
        _tank = State(initialValue: n(bike.tankL))
        _kmpl = State(initialValue: n(bike.mileageKMPL))
    }

    var body: some View {
        GKSheet(title: "Edit details", subtitle: bike.displayName, icon: "slider.horizontal.3", hue: GK.indigo,
                primary: "Save changes") {
            var u = bike
            u.nickname = nick.trimmingCharacters(in: .whitespaces).isEmpty ? nil : nick.trimmingCharacters(in: .whitespaces)
            let plate = reg.trimmingCharacters(in: .whitespaces)
            u.regNumber = plate.isEmpty ? nil : PlateView.format(plate)
            u.odometer = GK.parse(odo).map { Int($0) }
            u.engineCC = GK.parse(cc).map { Int($0) }; u.powerBHP = GK.parse(bhp); u.torqueNM = GK.parse(nm)
            u.weightKG = GK.parse(kg).map { Int($0) }; u.tankL = GK.parse(tank); u.mileageKMPL = GK.parse(kmpl)
            onSave(u)
        } content: {
            if !reg.trimmingCharacters(in: .whitespaces).isEmpty {
                PlateView(text: reg).frame(maxWidth: .infinity).padding(.vertical, 6)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Your bike")
                GKField(label: "Registration number", text: $reg, placeholder: "KA 01 EK 1500", icon: "rectangle.and.text.magnifyingglass",
                        caps: .characters, mono: true)
                GKField(label: "Odometer", text: $odo, placeholder: "18420", icon: "gauge.open.with.lines.needle.33percent",
                        unit: "km", keyboard: .numberPad)
                GKField(label: "Nickname", text: $nick, placeholder: "Daily rider", icon: "tag.fill", caps: .words)
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Fuel")
                HStack(spacing: 10) {
                    GKField(label: "Tank", text: $tank, placeholder: "13.5", unit: "L", keyboard: .decimalPad)
                    GKField(label: "Mileage", text: $kmpl, placeholder: "30", unit: "km/l", keyboard: .decimalPad)
                }
                if let t = GK.parse(tank), let m = GK.parse(kmpl) {
                    Label("About \(Int((t * m).rounded())) km on a full tank", systemImage: "fuelpump.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(GK.range).padding(.horizontal, 4)
                } else {
                    Text("Both together give you fuel range during rides.").cvText(12, color: CV.muted, inter: true).padding(.horizontal, 4)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Engine & chassis")
                HStack(spacing: 10) {
                    GKField(label: "Engine", text: $cc, placeholder: "373", unit: "cc", keyboard: .numberPad)
                    GKField(label: "Weight", text: $kg, placeholder: "171", unit: "kg", keyboard: .numberPad)
                }
                HStack(spacing: 10) {
                    GKField(label: "Power", text: $bhp, placeholder: "43", unit: "bhp", keyboard: .decimalPad)
                    GKField(label: "Torque", text: $nm, placeholder: "37", unit: "Nm", keyboard: .decimalPad)
                }
            }
            Button { confirmDelete = true } label: {
                Label("Remove from garage", systemImage: "trash")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(CV.danger)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(CV.danger.opacity(0.1), in: Capsule())
            }
            .buttonStyle(PressScale()).padding(.top, 6)
            .confirmationDialog("Remove \(bike.displayName)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { onDelete(); dismiss() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Its papers, service history and expenses on this phone are removed too.") }
        }
        .animation(.snappy(duration: 0.25), value: reg.isEmpty)
    }
}

// MARK: - Papers

struct UploadDocSheet: View {
    let bikeId: UUID
    let docType: DocType
    var existing: BikeDocument? = nil
    var onSave: (BikeDocument) -> Void

    @State private var number: String
    @State private var provider: String
    @State private var hasIssued: Bool
    @State private var issued: Date
    @State private var noExpiry: Bool
    @State private var expiry: Date

    init(bikeId: UUID, docType: DocType, existing: BikeDocument? = nil, onSave: @escaping (BikeDocument) -> Void) {
        self.bikeId = bikeId; self.docType = docType; self.existing = existing; self.onSave = onSave
        let renewing = existing?.isExpired == true
        _number = State(initialValue: renewing ? "" : existing?.number ?? "")
        _provider = State(initialValue: existing?.provider ?? "")
        _hasIssued = State(initialValue: renewing || existing?.issuedDate != nil || existing == nil)
        _issued = State(initialValue: renewing ? .now : existing?.issuedDate ?? .now)
        _noExpiry = State(initialValue: existing?.noExpiry ?? false)
        let def = Calendar.current.date(byAdding: docType == .puc ? .month : .year, value: docType == .puc ? 6 : docType == .rc ? 15 : docType == .licence ? 20 : 1, to: .now) ?? .now
        _expiry = State(initialValue: renewing ? def : existing?.expiryDate ?? def)
    }

    private var presets: [(String, Calendar.Component, Int)] {
        switch docType {
        case .puc: [("6 months", .month, 6), ("1 year", .year, 1)]
        case .insurance: [("1 year", .year, 1), ("3 years", .year, 3), ("5 years", .year, 5)]
        case .rc: [("15 years", .year, 15), ("5 years", .year, 5)]
        case .licence: [("20 years", .year, 20), ("5 years", .year, 5)]
        default: [("1 year", .year, 1)]
        }
    }

    var body: some View {
        GKSheet(title: existing == nil ? "Add \(docType.short)" : existing!.isExpired ? "Renew \(docType.short)" : docType.short,
                subtitle: docType.isRiderPaper ? "Shared across all your bikes" : "Stored only on this phone",
                icon: docType.icon, hue: GK.color(for: docType), primary: existing == nil ? "Save paper" : "Save changes") {
            var d = existing ?? BikeDocument(bikeId: bikeId, type: docType)
            if existing?.isExpired == true { d = BikeDocument(bikeId: bikeId, type: docType) }
            d.number = number.trimmingCharacters(in: .whitespaces).isEmpty ? nil : number.trimmingCharacters(in: .whitespaces)
            d.provider = provider.trimmingCharacters(in: .whitespaces).isEmpty ? nil : provider.trimmingCharacters(in: .whitespaces)
            d.issuedDate = hasIssued ? issued : nil
            d.noExpiry = noExpiry
            d.expiryDate = noExpiry ? nil : expiry
            onSave(d)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Details")
                GKField(label: docType.numberLabel, text: $number, placeholder: docType == .insurance ? "3005/2918/4471" : "KA0120230001234",
                        icon: "number", caps: .characters, mono: true)
                if let p = docType.providerLabel {
                    GKField(label: p, text: $provider, placeholder: docType == .insurance ? "ICICI Lombard" : docType == .puc ? "Shell, Indiranagar" : "KA-01 Koramangala",
                            icon: docType == .insurance ? "building.2.fill" : "mappin.circle.fill", caps: .words)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Validity")
                GKToggleRow(icon: "calendar.badge.checkmark", hue: GK.color(for: docType), title: "Valid from",
                            subtitle: "Shows how much of the term is left", isOn: $hasIssued)
                if hasIssued { GKDateRow(label: "Issued on", date: $issued, range: Date.distantPast...Date.now) }
                GKToggleRow(icon: "infinity", hue: GK.teal, title: "No expiry", subtitle: nil, isOn: $noExpiry)
                if !noExpiry {
                    GKDateRow(label: "Valid until", icon: "calendar.badge.exclamationmark", date: $expiry)
                    HStack(spacing: 8) {
                        Text("Quick:").cvText(12, color: CV.muted, inter: true)
                        ForEach(presets, id: \.0) { p in
                            Button {
                                expiry = Calendar.current.date(byAdding: p.1, value: p.2, to: hasIssued ? issued : .now) ?? expiry
                            } label: {
                                Text("+\(p.0)").cvText(12, .semibold, inter: true)
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .background(Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            Label("Kept on this phone only. Convoy never uploads your papers.", systemImage: "lock.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(CV.muted).padding(.horizontal, 4)
        }
    }
}

// MARK: - Service

struct AddServiceSheet: View {
    let bike: GarageBike
    var onSave: (ServiceEntry, CostEntry?) -> Void

    private static let kinds: [(String, String)] = [
        ("General service", "wrench.and.screwdriver.fill"), ("Oil change", "drop.fill"),
        ("Chain clean & lube", "link"), ("Brake pads", "exclamationmark.brakesignal"),
        ("Tyres", "circle.circle"), ("Battery", "minus.plus.batteryblock.fill"),
        ("Repair", "hammer.fill"), ("Other", "ellipsis"),
    ]
    @State private var kind = "General service"
    @State private var custom = ""
    @State private var date = Date()
    @State private var odo: String
    @State private var cost = ""
    @State private var remind = true
    @State private var nextKM: String
    @State private var nextDate = Calendar.current.date(byAdding: .month, value: 6, to: .now) ?? .now
    @State private var notes = ""

    init(bike: GarageBike, onSave: @escaping (ServiceEntry, CostEntry?) -> Void) {
        self.bike = bike; self.onSave = onSave
        _odo = State(initialValue: bike.odometer.map { "\($0)" } ?? "")
        _nextKM = State(initialValue: bike.odometer.map { "\($0 + 3000)" } ?? "")
    }

    var body: some View {
        GKSheet(title: "Log a service", subtitle: bike.displayName, icon: "wrench.and.screwdriver.fill", hue: GK.service,
                primary: "Save service", canSave: kind != "Other" || !custom.trimmingCharacters(in: .whitespaces).isEmpty) {
            let title = kind == "Other" ? custom.trimmingCharacters(in: .whitespaces) : kind
            let c = GK.parse(cost)
            let e = ServiceEntry(bikeId: bike.id, title: title, date: date, odometerKM: GK.parse(odo).map { Int($0) }, cost: c,
                                 notes: notes.isEmpty ? nil : notes,
                                 nextDueKM: remind ? GK.parse(nextKM).map { Int($0) } : nil, nextDueDate: remind ? nextDate : nil)
            onSave(e, c.map { CostEntry(bikeId: bike.id, category: "Service", amount: $0, date: date, notes: title) })
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "What was done")
                GKChips(options: Self.kinds.map(\.0), selection: $kind, label: { $0 },
                        icon: { k in Self.kinds.first { $0.0 == k }?.1 ?? "wrench" }, hue: { _ in GK.service })
                if kind == "Other" {
                    GKField(label: "Describe it", text: $custom, placeholder: "Clutch cable replaced", icon: "text.alignleft")
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "When")
                GKDateRow(label: "Date", date: $date, range: Date.distantPast...Date.now)
                HStack(spacing: 10) {
                    GKField(label: "Odometer", text: $odo, placeholder: "18420", unit: "km", keyboard: .numberPad)
                    GKField(label: "Cost", text: $cost, placeholder: "1,450", unit: "₹", keyboard: .decimalPad)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Next service")
                GKToggleRow(icon: "bell.badge.fill", hue: GK.service, title: "Track the next one",
                            subtitle: "Shown on your garage", isOn: $remind)
                if remind {
                    GKField(label: "Due at", text: $nextKM, placeholder: "21420", icon: "gauge.open.with.lines.needle.33percent",
                            unit: "km", keyboard: .numberPad)
                    GKDateRow(label: "Or by", date: $nextDate)
                }
            }
            GKField(label: "Notes", text: $notes, placeholder: "Workshop, parts used…", icon: "note.text")
        }
    }
}

// MARK: - Expense

struct AddExpenseSheet: View {
    let bikeId: UUID
    var onAdd: (CostEntry) -> Void
    @State private var amount = ""
    @State private var category = "Fuel"
    @State private var date = Date()
    @State private var note = ""

    var body: some View {
        GKSheet(title: "Add an expense", icon: "indianrupeesign", hue: GK.hue(forCost: category),
                primary: "Save expense", canSave: GK.parse(amount) != nil) {
            if let a = GK.parse(amount) {
                onAdd(CostEntry(bikeId: bikeId, category: category, amount: a, date: date, notes: note.isEmpty ? nil : note))
            }
        } content: {
            GKAmountField(text: $amount, hue: GK.hue(forCost: category))
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Category")
                GKChips(options: GK.costCategories, selection: $category, label: { $0 },
                        icon: { GK.icon(forCost: $0) }, hue: { GK.hue(forCost: $0) })
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Details")
                GKDateRow(label: "Date", date: $date, range: Date.distantPast...Date.now)
                GKField(label: "Note", text: $note, placeholder: category == "Fuel" ? "Full tank, Shell" : "What was it for?", icon: "note.text")
            }
        }
    }
}

// MARK: - Accessory

struct AddAccessorySheet: View {
    let bikeId: UUID
    var onAdd: (AccessoryItem) -> Void
    @State private var name = ""
    @State private var brand = ""
    @State private var cost = ""
    @State private var date = Date()

    private let ideas = ["Phone mount", "Crash guard", "Fog lights", "Tail bag", "Exhaust", "Seat cover", "USB charger", "Windscreen"]

    var body: some View {
        GKSheet(title: "Add accessory", icon: "puzzlepiece.extension.fill", hue: GK.parts, primary: "Add accessory",
                canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty) {
            var a = AccessoryItem(bikeId: bikeId, name: name.trimmingCharacters(in: .whitespaces),
                                  brand: brand.isEmpty ? nil : brand, cost: GK.parse(cost))
            a.addedDate = date
            onAdd(a)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "What is it")
                GKField(label: "Name", text: $name, placeholder: "Phone mount", icon: "puzzlepiece.extension.fill", caps: .words)
                FlowLayout(spacing: 8) {
                    ForEach(ideas, id: \.self) { i in
                        Button { name = i } label: {
                            Text(i).cvText(13, .medium, color: name == i ? CV.onAccent : CV.text.opacity(0.8), inter: true)
                                .padding(.horizontal, 12).frame(height: 32)
                                .background(name == i ? Color.white : Color.white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Details")
                GKField(label: "Brand", text: $brand, placeholder: "Bobo, Maddog", icon: "tag.fill", caps: .words)
                GKField(label: "Price", text: $cost, placeholder: "2,500", icon: "indianrupeesign", unit: "₹", keyboard: .decimalPad)
                GKDateRow(label: "Fitted on", date: $date, range: Date.distantPast...Date.now)
            }
            if GK.parse(cost) != nil {
                Text("The price is also added to this bike's costs.").cvText(12, color: CV.muted, inter: true).padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Gear

struct QuickGearAddSheet: View {
    var onSave: (GearItem) -> Void
    @State private var type: GearType = .helmet
    @State private var name = ""
    @State private var brand = ""
    @State private var size = ""
    @State private var condition: GearCondition = .new
    @State private var price = ""
    @State private var qty = 1
    @State private var bought = Date()
    @State private var warranty = false
    @State private var warrantyUntil = Calendar.current.date(byAdding: .year, value: 2, to: .now) ?? .now

    var body: some View {
        GKSheet(title: "Add riding gear", subtitle: "Helmet, jacket, gloves and more", icon: GK.icon(for: type), hue: GK.hue(for: type),
                primary: "Add to my gear") {
            var g = GearItem(type: type, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? type.rawValue : name.trimmingCharacters(in: .whitespaces),
                             brand: brand.isEmpty ? nil : brand, size: size.isEmpty ? nil : size, condition: condition,
                             cost: GK.parse(price), quantity: qty, hasWarranty: warranty, purchaseDate: bought)
            g.warrantyExpiry = warranty ? warrantyUntil : nil
            onSave(g)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Type")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(GearType.allCases, id: \.self) { t in
                        let on = type == t
                        Button { withAnimation(.snappy(duration: 0.2)) { type = t } } label: {
                            VStack(spacing: 7) {
                                Image(systemName: GK.icon(for: t)).font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(on ? CV.onAccent : GK.hue(for: t))
                                Text(t.rawValue).cvText(12, .semibold, color: on ? CV.onAccent : CV.text.opacity(0.8), inter: true)
                            }
                            .frame(maxWidth: .infinity).frame(height: 74)
                            .background(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(GK.fieldFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? .clear : GK.hairline, lineWidth: 1))
                        }
                        .buttonStyle(PressScale())
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Item")
                GKField(label: "Name", text: $name, placeholder: type == .helmet ? "AGV K6" : "Alpinestars T-GP Plus", icon: "textformat", caps: .words)
                HStack(spacing: 10) {
                    GKField(label: "Brand", text: $brand, placeholder: "AGV", caps: .words)
                    GKField(label: "Size", text: $size, placeholder: "L", caps: .characters)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Condition")
                GKChips(options: GearCondition.allCases, selection: $condition, label: \.rawValue)
            }
            VStack(alignment: .leading, spacing: 10) {
                GKSectionHeader(title: "Purchase")
                GKField(label: "Price (each)", text: $price, placeholder: "18,500", icon: "indianrupeesign", unit: "₹", keyboard: .decimalPad)
                GKStepperRow(label: "Quantity", value: $qty)
                GKDateRow(label: "Bought on", date: $bought, range: Date.distantPast...Date.now)
                GKToggleRow(icon: "checkmark.shield.fill", hue: CV.success, title: "Under warranty",
                            subtitle: "See how long it has left", isOn: $warranty)
                if warranty {
                    GKDateRow(label: "Warranty until", icon: "calendar.badge.clock", date: $warrantyUntil)
                    HStack(spacing: 8) {
                        Text("Quick:").cvText(12, color: CV.muted, inter: true)
                        ForEach([1, 2, 3, 5], id: \.self) { y in
                            Button { warrantyUntil = Calendar.current.date(byAdding: .year, value: y, to: bought) ?? warrantyUntil } label: {
                                Text("\(y) yr").cvText(12, .semibold, inter: true)
                                    .padding(.horizontal, 10).frame(height: 30).background(Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
}
