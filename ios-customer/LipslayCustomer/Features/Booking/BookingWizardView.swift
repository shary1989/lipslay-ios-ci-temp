import SwiftUI
import MapKit
import CoreLocation
import PhotosUI
import UIKit

/// 3-Step Booking Checkout Wizard (`BookingWizardScreen.kt` + `LOCK-153` + `LOCK-163` + `GIFT50` Live Quote + Reference Photos parity):
///  - Step 1: Services + **24-Shade Nail Polish Swatch Picker** / Spa Duration Options + **Reference Photos (`1..6`)** + Live Server Slots (`timezone=Asia/Dubai`)
///  - Step 2: Saved Addresses + **GPS / Interactive Map Pin Picker** + Save to `/account/addresses` + Phone, Notes & Reference Photos (`1..6`)
///  - Step 3: `LoyaltyPointsRow` + `POST /coupons/check` (`is_gift_wallet_coupon`, `promo_wallet_remaining_aed`) + **`POST /checkout/live-quote`**
///    Emerald **`🎁 Gift Wallet (12.5% Per Booking)`** banner + **`LOCK-163` Lipslay Wallet & Live Stripe Card** (`UniversalCheckoutSheet`)
///  - Submission: `POST /v1/mobile/booking/cart` -> `POST /v1/mobile/booking/checkout` (fallback `POST /order`) with `"reference_images": uploadedReferencePaths`.
struct BookingWizardView: View {
    struct UploadedReferenceItem: Identifiable, Equatable {
        let id = UUID()
        var previewImage: UIImage?
        var remotePath: String
        var isUploading: Bool
    }

    struct LiveCheckoutQuote: Equatable {
        let subtotalAed: Double
        let promoUsedAed: Double
        let promoRemainingAfterAed: Double
        let couponDiscountAed: Double
        let payableNowAed: Double
        let bannerTitle: String
        let bannerSubtitle: String
        let showBanner: Bool
    }

    @ObservedObject private var draft = BookingDraftStore.shared
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var wallet = AppEnvironment.shared.wallet
    @ObservedObject private var locationService = LocationService.shared
    @ObservedObject private var geo = GeoCityStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var step: Int = 1
    @State private var availableDates: [String] = Self.buildNext14Days()
    @State private var slots: [String] = []
    @State private var isLoadingSlots = false
    @State private var optionPickerTargetItem: BookingDraftItem?

    // Universal Booking Reference Photos (1..6)
    @State private var referencePickerItems: [PhotosPickerItem] = []
    @State private var referencePhotos: [UploadedReferenceItem] = []
    @State private var referenceUploadError: String? = nil

    // Step 2: Address + GPS Pin + Phone
    @State private var savedAddresses: [LipslayJSON] = []
    @State private var selectedAddressId: Int? = nil
    @State private var contactPhone: String = SessionStore.shared.phone
    @State private var city: String = SessionStore.shared.selectedCityDisplayName
    @State private var area: String = ""
    @State private var building: String = ""
    @State private var flatVilla: String = ""
    @State private var street: String = ""
    @State private var landmark: String = ""
    @State private var pinnedCoordinate: CLLocationCoordinate2D? = nil
    @State private var saveAddressToAccount: Bool = true
    @State private var showMapPinPicker = false

    // Step 3: Promo, Live Quote (GIFT50 12.5%), Loyalty & Payment (COD / Wallet / Stripe 3DS)
    @State private var paymentMethod: String = "cod" // "cod", "wallet", or "stripe"
    @State private var promoInput: String = ""
    @State private var promoStatusMessage: String? = nil
    @State private var isGiftWalletCouponActive: Bool = false
    @State private var isValidatingPromo = false
    @State private var liveQuote: LiveCheckoutQuote? = nil
    @State private var redeemLoyaltyToggle = false
    @State private var showUniversalCheckout = false
    @State private var showGuestLoginSheet = false
    @State private var isSubmitting = false
    @State private var submitError: String? = nil
    @State private var createdOrderCodes: [String] = []
    @State private var showSuccess = false

    private let api = AppEnvironment.shared.api

    private var uploadedReferencePaths: [String] {
        referencePhotos.map(\.remotePath).filter { !$0.isEmpty }
    }

    private var isUploadingAnyReferencePhoto: Bool {
        referencePhotos.contains(where: \.isUploading)
    }

    private var effectivePayableTotal: Double {
        if let q = liveQuote, q.payableNowAed > 0 {
            return max(0, q.payableNowAed - draft.loyaltyDiscount)
        }
        return draft.grandTotal
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                stepHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if showSuccess {
                            bookingSuccessCard
                        } else if draft.items.isEmpty {
                            LipslayEmptyState(
                                icon: "cart",
                                title: "Your booking cart is empty",
                                subtitle: "Add one or more salon or spa services to book an appointment."
                            )
                        } else {
                            switch step {
                            case 1:
                                step1ScheduleAndItems
                            case 2:
                                step2AddressAndNotes
                            default:
                                step3PaymentAndConfirm
                            }
                        }
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)

                if !showSuccess && !draft.items.isEmpty {
                    bottomNavigationDock
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Book Appointment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if draft.selectedDate.isEmpty, let first = availableDates.first {
                    draft.selectedDate = first
                }
                if contactPhone.isEmpty {
                    contactPhone = session.phone
                }
                if !draft.promoCode.isEmpty && promoInput.isEmpty {
                    promoInput = draft.promoCode
                }
                await geo.loadIfNeeded()
                await loadSlots()
                await loadSavedAddresses()
                if session.isLoggedIn {
                    await wallet.fetchBalance()
                    await refreshLiveQuote()
                    if wallet.balance >= effectivePayableTotal && effectivePayableTotal > 0 {
                        paymentMethod = "wallet"
                    }
                } else {
                    await refreshLiveQuote()
                }
            }
            .onChange(of: draft.subtotal) { _, _ in
                Task { await refreshLiveQuote() }
            }
            .onChange(of: draft.promoCode) { _, _ in
                Task { await refreshLiveQuote() }
            }
            .onChange(of: paymentMethod) { _, _ in
                Task { await refreshLiveQuote() }
            }
            .onChange(of: referencePickerItems) { _, picked in
                guard !picked.isEmpty else { return }
                Task { await handlePickedReferencePhotos(picked) }
            }
            .sheet(item: $optionPickerTargetItem) { targetItem in
                ServiceOptionSwatchPickerSheet(item: targetItem) { chosenOption in
                    draft.updateOption(for: targetItem.id, option: chosenOption)
                    optionPickerTargetItem = nil
                    Task { await loadSlots() }
                }
            }
            .sheet(isPresented: $showMapPinPicker) {
                BookingMapPinPickerSheet(
                    initialCoordinate: pinnedCoordinate ?? locationService.lastLocation?.coordinate,
                    citySlug: session.selectedCity
                ) { coord, resolvedDistrict in
                    pinnedCoordinate = coord
                    if area.trimmingCharacters(in: .whitespaces).isEmpty && !resolvedDistrict.isEmpty {
                        area = resolvedDistrict
                    }
                }
            }
            .sheet(isPresented: $showUniversalCheckout) {
                UniversalCheckoutSheet(
                    title: "Doorstep Beauty Booking",
                    subtitle: "\(draft.totalCount) service(s) • \(draft.selectedDate) (\(draft.selectedSlot))",
                    totalAmount: effectivePayableTotal,
                    currency: wallet.currency,
                    purpose: "booking_checkout",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task {
                            await finalizeOrderPost(
                                resolvedMethod: completion.backendPaymentMethod,
                                paymentIntentId: completion.paymentIntentId,
                                sessionId: completion.sessionId,
                                paymentMethodId: completion.paymentMethodId
                            )
                        }
                    }
                )
            }
            .sheet(isPresented: $showGuestLoginSheet) {
                LoginView(vm: AppEnvironment.shared.auth) {
                    showGuestLoginSheet = false
                }
            }
            .onChange(of: session.isLoggedIn) { _, loggedIn in
                if loggedIn {
                    showGuestLoginSheet = false
                    submitError = nil
                    if contactPhone.isEmpty { contactPhone = session.phone }
                    Task {
                        await loadSavedAddresses()
                        await wallet.fetchBalance()
                        await refreshLiveQuote()
                    }
                }
            }
        }
    }

    // MARK: - Step Header

    private var stepHeader: some View {
        HStack(spacing: 8) {
            stepBadge(1, "Schedule")
            Rectangle().fill(step >= 2 ? LipslayPalette.coral : LipslayPalette.border).frame(height: 2)
            stepBadge(2, "Address")
            Rectangle().fill(step >= 3 ? LipslayPalette.coral : LipslayPalette.border).frame(height: 2)
            stepBadge(3, "Payment")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(LipslayPalette.surface2)
    }

    private func stepBadge(_ num: Int, _ label: String) -> some View {
        let active = step >= num
        return HStack(spacing: 6) {
            Circle()
                .fill(active ? LipslayPalette.coral : LipslayPalette.subtle.opacity(0.3))
                .frame(width: 24, height: 24)
                .overlay(Text("\(num)").font(.system(size: 12, weight: .bold)).foregroundColor(.white))
            Text(label)
                .font(.labelMedium)
                .foregroundColor(active ? LipslayPalette.ink : LipslayPalette.mute)
        }
    }

    // MARK: - Shared Reference Photos Picker (`1..6` Images)

    private var referencePhotosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("📷 Reference Photos (Optional, up to 6)")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text("\(referencePhotos.count)/6")
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.mute)
            }

            Text("Share nail art, hair style, makeup inspiration, or room photos for your specialist.")
                .font(.caption)
                .foregroundColor(LipslayPalette.mute)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if referencePhotos.count < 6 {
                        PhotosPicker(
                            selection: $referencePickerItems,
                            maxSelectionCount: max(1, 6 - referencePhotos.count),
                            matching: .images
                        ) {
                            VStack(spacing: 5) {
                                Image(systemName: "camera.badge.ellipsis")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundColor(LipslayPalette.coral)
                                Text("Add Photo")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(LipslayPalette.coral)
                            }
                            .frame(width: 76, height: 76)
                            .background(LipslayPalette.coral.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(LipslayPalette.coral.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [4]))
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(referencePhotos) { item in
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if let uiImg = item.previewImage {
                                    Image(uiImage: uiImg)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    LipslayAsyncImage(path: item.remotePath)
                                }
                            }
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(LipslayPalette.border, lineWidth: 1)
                            )

                            if item.isUploading {
                                ZStack {
                                    Color.black.opacity(0.42)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    ProgressView()
                                        .tint(.white)
                                        .scaleEffect(0.8)
                                }
                                .frame(width: 76, height: 76)
                            }

                            Button {
                                referencePhotos.removeAll { $0.id == item.id }
                            } label: {
                                Text("✕")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundColor(.white)
                                    .frame(width: 20, height: 20)
                                    .background(Color.black.opacity(0.75))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: 5, y: -5)
                        }
                        .padding(.top, 5)
                        .padding(.trailing, 5)
                    }
                }
            }

            if let refErr = referenceUploadError {
                Text(refErr)
                    .font(.caption)
                    .foregroundColor(LipslayPalette.danger)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    // MARK: - Step 1: Services, 24-Shade Nail Swatch / Duration Picker, Reference Photos & Live Slots

    private var step1ScheduleAndItems: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let expertName = draft.selectedExpertName, !expertName.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "person.badge.shield.checkmark.fill")
                        .foregroundColor(LipslayPalette.coral)
                    Text("Specialist: \(expertName)")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Spacer()
                }
                .padding(12)
                .background(LipslayPalette.coral.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }

            HStack {
                Text("Selected Services").font(.titleMedium).foregroundColor(LipslayPalette.ink)
                Spacer()
                Text("~\(draft.totalDurationMinutes) min total")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(LipslayPalette.mute)
            }

            ForEach(draft.items) { item in
                let hasOptions = !Self.availableOptions(for: item).isEmpty
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name)
                                .font(.bodyLarge.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)

                            if let optLabel = item.optionLabel, !optLabel.isEmpty {
                                HStack(spacing: 6) {
                                    if let hex = item.optionHex, let swatchColor = Self.colorFromHexString(hex) {
                                        Circle()
                                            .fill(swatchColor)
                                            .frame(width: 14, height: 14)
                                            .overlay(Circle().stroke(LipslayPalette.border, lineWidth: 1))
                                    }
                                    Text(optLabel)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.coral)
                                }
                            }

                            Text("AED \(Money.format(item.price)) × \(item.quantity) • \(item.duration)")
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        Spacer()
                        HStack(spacing: 10) {
                            Button { draft.decrement(itemKey: item.id) } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Text("\(item.quantity)").font(.titleSmall)
                            Button { draft.increment(itemKey: item.id) } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(LipslayPalette.coral)
                            }
                        }
                    }

                    if hasOptions {
                        Button {
                            optionPickerTargetItem = item
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.optionHex != nil ? "paintpalette.fill" : "slider.horizontal.3")
                                    .font(.caption)
                                Text(item.optionHex != nil ? "Choose from 24 Nail Polish Shades" : "Customize Session Duration")
                                    .font(.caption.weight(.bold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                            }
                            .foregroundColor(LipslayPalette.navBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(LipslayPalette.pageBg)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }

            referencePhotosSection

            // LOCK-254: Official 4-Staff Specialist Chooser (Simran, Nazia, Mahak, Mr. Zain)
            specialistChooserSection

            Text("Select Date (UAE Time)").font(.titleMedium).foregroundColor(LipslayPalette.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(availableDates, id: \.self) { dateStr in
                        let selected = draft.selectedDate == dateStr
                        Button {
                            draft.selectedDate = dateStr
                            draft.selectedSlot = ""
                            Task { await loadSlots() }
                        } label: {
                            Text(dateStr)
                                .font(.labelLarge)
                                .foregroundColor(selected ? .white : LipslayPalette.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(selected ? LipslayPalette.coral : LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Text("Available Time Slots").font(.titleMedium).foregroundColor(LipslayPalette.ink)
                Spacer()
                if isLoadingSlots { ProgressView().scaleEffect(0.8) }
            }

            if isLoadingSlots && slots.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Checking live specialist availability in Asia/Dubai…")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }
                .padding(.vertical, 12)
            } else if slots.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("No available slots on \(draft.selectedDate)", systemImage: "calendar.badge.exclamationmark")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.amber)
                    Text("All specialists are booked for this date or outside operating hours. Please pick another date above.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(slots, id: \.self) { slot in
                        let selected = draft.selectedSlot == slot
                        Button {
                            draft.selectedSlot = slot
                            submitError = nil
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "clock")
                                Text(slot).lineLimit(1)
                            }
                            .font(.labelLarge)
                            .foregroundColor(selected ? .white : LipslayPalette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(selected ? LipslayPalette.navBlue : LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let err = submitError {
                Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
            }
        }
    }

    // MARK: - Step 2: Saved Addresses + GPS / Map Pin Picker + Notes + Reference Photos

    private var step2AddressAndNotes: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    locationService.request()
                    if let coord = locationService.lastLocation?.coordinate {
                        pinnedCoordinate = coord
                    }
                    showMapPinPicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                        Text(pinnedCoordinate == nil ? "Drop Map Pin / GPS" : "Map Pin Saved ✓")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(pinnedCoordinate == nil ? LipslayPalette.coral : LipslayPalette.emerald)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    locationService.request()
                    if let loc = locationService.lastLocation {
                        pinnedCoordinate = loc.coordinate
                        Task { await reverseGeocodePin(loc.coordinate) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                        Text("Use GPS")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.navBlue)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if !savedAddresses.isEmpty {
                Text("Saved Addresses").font(.titleMedium).foregroundColor(LipslayPalette.ink)
                ForEach(Array(savedAddresses.enumerated()), id: \.offset) { _, addr in
                    let id = addr.int("id")
                    let isSel = selectedAddressId == id
                    Button {
                        selectedAddressId = id
                        city = addr.string("city", default: city)
                        area = addr.string("area").isEmpty ? addr.string("district") : addr.string("area")
                        building = addr.string("building")
                        flatVilla = addr.string("flat_villa")
                        street = addr.string("street")
                        landmark = addr.string("landmark")
                        let lat = addr.double("latitude", default: addr.double("lat", default: 0))
                        let lng = addr.double("longitude", default: addr.double("lng", default: 0))
                        if abs(lat) > 1 && abs(lng) > 1 {
                            pinnedCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                        } else {
                            pinnedCoordinate = nil
                        }
                    } label: {
                        HStack {
                            Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(isSel ? LipslayPalette.coral : LipslayPalette.mute)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(addr.string("label", default: "Home")).font(.titleSmall).foregroundColor(LipslayPalette.ink)
                                Text("\(addr.string("flat_villa")) \(addr.string("building")), \(addr.string("area")), \(addr.string("city"))")
                                    .font(.bodySmall).foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("Doorstep Service Address (UAE)").font(.titleMedium).foregroundColor(LipslayPalette.ink)

            Menu {
                ForEach(geo.pickerCitiesWithoutAll) { c in
                    Button(c.name) { city = c.name }
                }
            } label: {
                HStack {
                    Text("Emirate: \(city)").foregroundColor(LipslayPalette.ink)
                    Spacer()
                    Image(systemName: "chevron.down").foregroundColor(LipslayPalette.mute)
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
            }

            addressField("Contact Mobile (+971…)", text: $contactPhone, keyboard: .phonePad)
            addressField("District / Area (e.g. Dubai Marina, Al Reem, Al Majaz)", text: $area)
            addressField("Building Name or Villa Community", text: $building)
            addressField("Flat / Villa Number", text: $flatVilla)
            addressField("Street / Road (optional)", text: $street)
            addressField("Nearby Landmark (optional)", text: $landmark)

            if session.isLoggedIn && selectedAddressId == nil {
                Toggle("Save to My Addresses for 1-tap future bookings", isOn: $saveAddressToAccount)
                    .font(.caption)
                    .tint(LipslayPalette.coral)
            }

            Text("Special Instructions / Allergies").font(.titleMedium).foregroundColor(LipslayPalette.ink)
            TextField("Any notes or shade preferences for your specialist…", text: $draft.notes, axis: .vertical)
                .lineLimit(2...4)
                .padding(14)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

            referencePhotosSection

            if let err = submitError {
                Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
            }
        }
    }

    private func addressField(_ placeholder: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(keyboard)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
    }

    // MARK: - Step 3: Promo, Emerald `🎁 Gift Wallet (12.5% Per Booking)` Live Quote & `LOCK-163` Wallet + Stripe

    private var step3PaymentAndConfirm: some View {
        let giftWalletCredit = max(wallet.promoBalanceAed, wallet.bonusBalance)
        return VStack(alignment: .leading, spacing: 16) {
            // Live Lipslay Wallet Balance Banner
            HStack(spacing: 12) {
                Image(systemName: "wallet.pass.fill")
                    .font(.title3)
                    .foregroundColor(LipslayPalette.emerald)
                    .frame(width: 36, height: 36)
                    .background(LipslayPalette.emerald.opacity(0.14))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Lipslay Wallet Balance")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.mute)
                    HStack(spacing: 6) {
                        Text("\(wallet.currency) \(String(format: "%.2f", wallet.balance))")
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                        if giftWalletCredit > 0 {
                            Text("🎁 +\(Money.format(giftWalletCredit)) Gift")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LipslayPalette.emerald.opacity(0.14))
                                .foregroundColor(LipslayPalette.emerald)
                                .clipShape(Capsule())
                        }
                    }
                }
                Spacer()
                if wallet.balance >= effectivePayableTotal && effectivePayableTotal > 0 {
                    Text("COVERS TOTAL")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(LipslayPalette.emerald.opacity(0.15))
                        .foregroundColor(LipslayPalette.emerald)
                        .clipShape(Capsule())
                } else if wallet.balance > 0 {
                    Button("Split Pay") {
                        paymentMethod = "wallet"
                        showUniversalCheckout = true
                    }
                    .font(.labelSmall)
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
                }
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

            // Emerald 🎁 Gift Wallet (12.5% Per Booking) Live Quote Banner
            if let q = liveQuote, q.showBanner {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(q.bannerTitle)
                            .font(.system(size: 13.5, weight: .heavy))
                            .foregroundColor(Color.adaptive(light: Color(hex: 0x065F46), dark: Color(hex: 0x6EE7B7)))
                        Spacer()
                        if q.promoUsedAed > 0 {
                            Text("-AED \(Money.format(q.promoUsedAed))")
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color(hex: 0x059669))
                                .clipShape(Capsule())
                        }
                    }

                    if !q.bannerSubtitle.isEmpty {
                        Text(q.bannerSubtitle)
                            .font(.system(size: 12))
                            .foregroundColor(Color.adaptive(light: Color(hex: 0x047857), dark: Color(hex: 0xA7F3D0)))
                    }

                    HStack {
                        Text("Gift Wallet Remaining After: AED \(Money.format(q.promoRemainingAfterAed))")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.adaptive(light: Color(hex: 0x065F46), dark: Color(hex: 0x6EE7B7)))
                        Spacer()
                        Text("Payable Now: AED \(Money.format(effectivePayableTotal))")
                            .font(.system(size: 11.5, weight: .heavy))
                            .foregroundColor(Color.adaptive(light: Color(hex: 0x064E3B), dark: .white))
                    }
                }
                .padding(14)
                .background(Color.adaptive(light: Color(hex: 0xECFDF5), dark: Color(hex: 0x064E3B).opacity(0.65)))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(Color(hex: 0x10B981).opacity(0.55), lineWidth: 1.2)
                )
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }

            // LoyaltyPointsRow (Redeemable Gems)
            LoyaltyPointsRow(
                availablePoints: wallet.loyaltyPoints,
                isRedeemed: $redeemLoyaltyToggle,
                maxDiscountCap: max(0, draft.subtotal - draft.promoDiscount)
            ) { redeemedPts, discountAed in
                draft.loyaltyPointsRedeemed = redeemedPts
                draft.loyaltyDiscount = discountAed
            }

            // Multi-Endpoint Coupon / Promo Check (including GIFT50 `/coupons/check`)
            Text("Promo / Gift Wallet Code").font(.titleMedium).foregroundColor(LipslayPalette.ink)
            HStack(spacing: 8) {
                TextField("Enter code (e.g. GIFT50, WELCOME30 or LIPS20)", text: $promoInput)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                Button {
                    Task { await applyPromo() }
                } label: {
                    if isValidatingPromo {
                        ProgressView().tint(.white)
                            .frame(width: 56, height: 46)
                    } else {
                        Text("Apply")
                            .font(.labelLarge)
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 46)
                    }
                }
                .background(LipslayPalette.navBlue)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                .disabled(isValidatingPromo)

                if !draft.promoCode.isEmpty {
                    Button {
                        draft.promoCode = ""
                        draft.promoDiscount = 0
                        promoInput = ""
                        promoStatusMessage = nil
                        isGiftWalletCouponActive = false
                        Task { await refreshLiveQuote() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.mute)
                    }
                }
            }
            if let msg = promoStatusMessage {
                Text(msg)
                    .font(.bodySmall)
                    .foregroundColor((draft.promoDiscount > 0 || isGiftWalletCouponActive) ? LipslayPalette.emerald : LipslayPalette.amber)
            }

            // Payment Method: Cash on Delivery (default for instant guest/auth UAE booking) + Lipslay Wallet + Live Stripe 3DS
            Text("Payment Method").font(.titleMedium).foregroundColor(LipslayPalette.ink)
            paymentOption(
                id: "cod",
                icon: "banknote.fill",
                title: "💵 Cash / Card at Doorstep (Pay After Service)",
                subtitle: "Zero upfront charge · Pay specialist after your home service"
            )
            if session.isLoggedIn {
                paymentOption(
                    id: "wallet",
                    icon: "wallet.pass.fill",
                    title: "👛 Pay with Lipslay Wallet",
                    subtitle: wallet.balance >= effectivePayableTotal
                        ? "Available: \(wallet.currency) \(String(format: "%.2f", wallet.balance)) — instant 1-tap wallet payment"
                        : "Available: \(wallet.currency) \(String(format: "%.2f", wallet.balance)) — top up shortfall via Live Stripe 3DS"
                )
            }
            paymentOption(
                id: "stripe",
                icon: "creditcard.fill",
                title: "💳 Live Debit / Credit Card (Stripe 3DS)",
                subtitle: "Inline Real-Time Card, Saved Cards, or Stripe PaymentSheet"
            )

            // Order Summary Card
            VStack(spacing: 10) {
                summaryRow("Services Subtotal (\(draft.totalCount))", "AED \(Money.format(draft.subtotal))")
                summaryRow("Doorstep Transport Fee", "AED \(Money.format(draft.transportFee))")
                if let q = liveQuote, q.promoUsedAed > 0 {
                    summaryRow("🎁 Gift Wallet (12.5%)", "-AED \(Money.format(q.promoUsedAed))", color: LipslayPalette.emerald)
                }
                if draft.promoDiscount > 0 {
                    summaryRow("Coupon Discount (\(draft.promoCode))", "-AED \(Money.format(draft.promoDiscount))", color: LipslayPalette.emerald)
                }
                if draft.loyaltyDiscount > 0 {
                    summaryRow("Loyalty Gems (\(draft.loyaltyPointsRedeemed) pts)", "-AED \(Money.format(draft.loyaltyDiscount))", color: LipslayPalette.emerald)
                }
                if !referencePhotos.isEmpty {
                    summaryRow("📷 Reference Photos Attached", "\(referencePhotos.count) photo(s)")
                }
                Divider()
                HStack {
                    Text("Total Payable").font(.titleMedium).foregroundColor(LipslayPalette.ink)
                    Spacer()
                    Text("AED \(Money.format(effectivePayableTotal))")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.coral)
                }
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            if let err = submitError {
                Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
            }
        }
    }

    private func paymentOption(id: String, icon: String, title: String, subtitle: String) -> some View {
        let selected = paymentMethod == id
        return Button {
            paymentMethod = id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.navBlue)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.titleSmall).foregroundColor(LipslayPalette.ink)
                    Text(subtitle).font(.bodySmall).foregroundColor(LipslayPalette.mute)
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(selected ? LipslayPalette.coral : Color.clear, lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func summaryRow(_ label: String, _ value: String, color: Color = LipslayPalette.ink) -> some View {
        HStack {
            Text(label).font(.bodyMedium).foregroundColor(LipslayPalette.mute)
            Spacer()
            Text(value).font(.titleSmall).foregroundColor(color)
        }
    }

    // MARK: - Bottom Dock

    private var bottomNavigationDock: some View {
        HStack(spacing: 12) {
            if step > 1 {
                LipslayOutlineButton(title: "Back") {
                    submitError = nil
                    step -= 1
                }
                .frame(width: 110)
            }
            LipslayPrimaryButton(
                title: step < 3 ? "Continue" : "Pay & Confirm (AED \(Money.format(effectivePayableTotal)))",
                icon: step < 3 ? nil : "lock.shield.fill",
                enabled: !isSubmitting && !isUploadingAnyReferencePhoto && (step != 1 || !slots.isEmpty),
                busy: isSubmitting || isUploadingAnyReferencePhoto
            ) {
                if step == 1 {
                    guard !slots.isEmpty else {
                        submitError = "Please select a date with available time slots."
                        return
                    }
                    if draft.selectedSlot.isEmpty, let first = slots.first {
                        draft.selectedSlot = first
                    }
                    submitError = nil
                    step = 2
                } else if step == 2 {
                    let cleanArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanFlat = flatVilla.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanArea.isEmpty else {
                        submitError = "Please enter your district / neighborhood or drop a GPS pin."
                        return
                    }
                    guard !LipslayBookingStaffDirectory.containsEmailLikeAddress(cleanArea),
                          !LipslayBookingStaffDirectory.containsEmailLikeAddress(cleanFlat) else {
                        submitError = "Please enter your actual Villa / Flat / Building & Area address (not an email address)."
                        return
                    }
                    guard let normalizedPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(contactPhone) else {
                        submitError = "Please enter a valid mobile number (e.g. +971 50 XXX XXXX) so our specialist can reach you."
                        return
                    }
                    contactPhone = normalizedPhone
                    submitError = nil
                    if session.isLoggedIn && selectedAddressId == nil && saveAddressToAccount {
                        Task { await persistNewAddress() }
                    }
                    step = 3
                    Task {
                        if session.isLoggedIn {
                            await wallet.fetchBalance()
                        }
                        await refreshLiveQuote()
                        if session.isLoggedIn && wallet.balance >= effectivePayableTotal && effectivePayableTotal > 0 {
                            paymentMethod = "wallet"
                        }
                    }
                } else {
                    Task { await submitBooking() }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(LipslayPalette.pageBg)
    }

    // MARK: - Success State

    private var bookingSuccessCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(LipslayGradients.coralCta)
            Text("Booking Confirmed!")
                .font(.headlineMedium)
                .foregroundColor(LipslayPalette.ink)
            if !createdOrderCodes.isEmpty {
                Text("Order Code: #\(createdOrderCodes.joined(separator: ", #"))")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.navBlue)
            }
            Text("Your verified specialist has been dispatched. View your 4-digit Start OTP, reference photos, and live arrival radar in My Bookings.")
                .font(.bodyMedium)
                .foregroundColor(LipslayPalette.mute)
                .multilineTextAlignment(.center)

            LipslayPrimaryButton(title: "Done") {
                dismiss()
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    // MARK: - Reference Photo Upload (`POST /v1/mobile/booking/reference-images`)

    @MainActor
    private func handlePickedReferencePhotos(_ picked: [PhotosPickerItem]) async {
        referencePickerItems = []
        referenceUploadError = nil

        let remainingSlots = max(0, 6 - referencePhotos.count)
        guard remainingSlots > 0 else { return }

        for (idx, pickerItem) in picked.prefix(remainingSlots).enumerated() {
            guard let rawData = try? await pickerItem.loadTransferable(type: Data.self) else { continue }
            let uiImage = UIImage(data: rawData)
            let jpegData = uiImage?.jpegData(compressionQuality: 0.82) ?? rawData

            let placeholder = UploadedReferenceItem(
                previewImage: uiImage,
                remotePath: "",
                isUploading: true
            )
            referencePhotos.append(placeholder)
            let itemId = placeholder.id

            do {
                let res = try await api.postMultipart(
                    "/v1/mobile/booking/reference-images",
                    fileData: jpegData,
                    filename: "ref_\(Int(Date().timeIntervalSince1970))_\(idx).jpg",
                    fieldName: "image",
                    mimeType: "image/jpeg"
                )
                let d = res.json("data").object != nil ? res.json("data") : res
                let extractedPath = [
                    d.string("path"),
                    d.string("url"),
                    d.string("image_url"),
                    d.string("file_path"),
                    d.string("reference_image"),
                    res.string("path"),
                    res.string("url"),
                    d.stringArray("paths").first ?? "",
                    d.stringArray("reference_images").first ?? "",
                    d.stringArray("images").first ?? ""
                ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""

                if let targetIdx = referencePhotos.firstIndex(where: { $0.id == itemId }) {
                    if !extractedPath.isEmpty {
                        referencePhotos[targetIdx].remotePath = extractedPath
                        referencePhotos[targetIdx].isUploading = false
                    } else {
                        referencePhotos.remove(at: targetIdx)
                        referenceUploadError = "Reference photo uploaded without path; please retry."
                    }
                }
            } catch {
                referencePhotos.removeAll { $0.id == itemId }
                referenceUploadError = (error as? ApiError)?.message ?? error.localizedDescription
            }
        }
    }

    // MARK: - LOCK-254 4-Staff Official Specialist Chooser

    private var specialistChooserSection: some View {
        let isPackage = LipslayBookingStaffDirectory.isLipslayPackageBooking(
            serviceNames: draft.items.map(\.name),
            initialExpertId: draft.selectedExpertId ?? 0
        )
        let activeExpertId: Int = {
            if let cur = draft.selectedExpertId, cur > 0 {
                let norm = LipslayBookingStaffDirectory.normalizeToUserId(cur)
                if !isPackage || LipslayBookingStaffDirectory.isOfficialPackageSpecialist(norm) {
                    return norm
                }
            }
            return LipslayBookingStaffDirectory.preferredSpecialist(
                for: draft.items.map(\.name),
                currentExpertId: draft.selectedExpertId
            ).userId
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Choose Specialist")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text(isPackage ? "Official UAE Team" : "Verified Pros")
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.coral)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(LipslayBookingStaffDirectory.officialPackageSpecialists) { spec in
                        let isSelected = activeExpertId == spec.userId
                        Button {
                            draft.selectedExpertId = spec.userId
                            draft.selectedExpertName = spec.name
                            draft.selectedSlot = ""
                            Task { await loadSlots() }
                        } label: {
                            HStack(spacing: 10) {
                                LipslayAsyncImage(path: spec.avatarUrl)
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(spec.name)
                                        .font(.labelLarge)
                                        .foregroundColor(isSelected ? .white : LipslayPalette.ink)
                                    Text(spec.roleLabel)
                                        .font(.caption2)
                                        .foregroundColor(isSelected ? .white.opacity(0.9) : LipslayPalette.mute)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(isSelected ? LipslayPalette.coral : LipslayPalette.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(isSelected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear {
            if draft.selectedExpertId == nil || (isPackage && !LipslayBookingStaffDirectory.isOfficialPackageSpecialist(draft.selectedExpertId ?? 0)) {
                let pref = LipslayBookingStaffDirectory.preferredSpecialist(
                    for: draft.items.map(\.name),
                    currentExpertId: draft.selectedExpertId
                )
                draft.selectedExpertId = pref.userId
                draft.selectedExpertName = pref.name
            }
        }
    }

    // MARK: - Live Checkout Quote (`POST /checkout/live-quote`)

    @MainActor
    private func refreshLiveQuote() async {
        guard draft.subtotal > 0 else {
            liveQuote = nil
            return
        }
        let body: [String: Any] = [
            "subtotal_aed": draft.subtotal,
            "subtotal": draft.subtotal,
            "order_total": draft.subtotal,
            "transport_fee": draft.transportFee,
            "payment_method": paymentMethod,
            "city": city,
            "coupon_code": draft.promoCode,
            "service_ids": draft.items.map(\.serviceId)
        ]

        guard let res = try? await api.post("/checkout/live-quote", body) else {
            return
        }
        let d = res.json("data").object != nil ? res.json("data") : res
        let banner = d.json("promo_banner").object != nil ? d.json("promo_banner") : res.json("promo_banner")

        let promoUsed = d.double("promo_used_aed", default: res.double("promo_used_aed", default: 0))
        let promoRem = d.double(
            "promo_remaining_after_aed",
            default: d.double(
                "promo_wallet_remaining_aed",
                default: res.double("promo_remaining_after_aed", default: max(0, wallet.promoBalanceAed - promoUsed))
            )
        )
        let couponDisc = d.double("coupon_discount_aed", default: draft.promoDiscount)
        let payableNow = d.double(
            "payable_now_aed",
            default: res.double(
                "payable_now_aed",
                default: max(0, draft.subtotal + draft.transportFee - promoUsed - couponDisc)
            )
        )
        let autoGiftTitle = d.string("congratulation_title", default: res.string("congratulation_title"))
        let autoGiftMsg = d.string("congratulation_message", default: res.string("congratulation_message"))
        let title = !autoGiftTitle.isEmpty
            ? autoGiftTitle
            : banner.string("title", default: "🎁 Gift Wallet (12.5% Per Booking)")
        let subtitle = !autoGiftMsg.isEmpty
            ? autoGiftMsg
            : banner.string(
                "subtitle",
                default: promoUsed > 0
                    ? "AED \(Money.format(promoUsed)) (12.5%) automatically applied from your Gift Wallet!"
                    : ""
            )
        let shouldShow = banner.object != nil || promoUsed > 0 || isGiftWalletCouponActive

        if promoUsed > 0 || !isGiftWalletCouponActive {
            liveQuote = LiveCheckoutQuote(
                subtotalAed: d.double("subtotal_aed", default: draft.subtotal),
                promoUsedAed: promoUsed,
                promoRemainingAfterAed: promoRem,
                couponDiscountAed: couponDisc,
                payableNowAed: payableNow,
                bannerTitle: title,
                bannerSubtitle: subtitle,
                showBanner: shouldShow
            )
        }
    }

    // MARK: - API Calls

    private func loadSlots() async {
        isLoadingSlots = true
        defer { isLoadingSlots = false }

        let serviceIdsCsv = Array(Set(draft.items.map(\.serviceId))).map(String.init).joined(separator: ",")
        let totalDur = draft.totalDurationMinutes
        var comps = URLComponents()
        var qItems = [
            URLQueryItem(name: "date", value: draft.selectedDate),
            URLQueryItem(name: "service_ids", value: serviceIdsCsv),
            URLQueryItem(name: "total_duration", value: "\(totalDur)"),
            URLQueryItem(name: "timezone", value: "Asia/Dubai"),
            URLQueryItem(name: "city", value: session.selectedCity)
        ]
        if let expId = draft.selectedExpertId, expId > 0 {
            qItems.append(URLQueryItem(name: "expert_id", value: "\(expId)"))
            qItems.append(URLQueryItem(name: "staff_id", value: "\(expId)"))
        }
        comps.queryItems = qItems
        let qStr = comps.percentEncodedQuery ?? "date=\(draft.selectedDate)&timezone=Asia/Dubai"

        let candidatePaths = [
            "/v1/mobile/booking/slots?\(qStr)",
            "/booking/available-slots?\(qStr)"
        ]

        for path in candidatePaths {
            if let obj = try? await api.get(path) {
                let parsed = Self.extractAvailableSlots(from: obj)
                if !parsed.isEmpty {
                    slots = parsed
                    if draft.selectedSlot.isEmpty || !parsed.contains(draft.selectedSlot) {
                        draft.selectedSlot = parsed.first ?? ""
                    }
                    return
                }
            }
        }
        slots = []
        draft.selectedSlot = ""
    }

    private static func extractAvailableSlots(from obj: LipslayJSON) -> [String] {
        var parsed: [String] = []
        let dataObj = obj.json("data")
        let slotArrays = [
            obj.jsonArray("slots"),
            dataObj.jsonArray("slots"),
            obj.jsonArray("available_slots"),
            dataObj.jsonArray("available_slots")
        ]
        for arr in slotArrays {
            for s in arr {
                if s.value("available").raw != nil && !s.bool("available", default: true) {
                    continue
                }
                if let rawStr = s.string, !rawStr.isEmpty {
                    parsed.append(rawStr)
                    continue
                }
                let label = !s.string("label").isEmpty
                    ? s.string("label")
                    : (!s.string("time").isEmpty ? s.string("time") : "\(s.string("time_start")) – \(s.string("time_end"))")
                let cleaned = label.trimmingCharacters(in: CharacterSet(charactersIn: " –-"))
                if !cleaned.isEmpty {
                    parsed.append(label)
                }
            }
        }
        for g in obj.jsonArray("groups") + dataObj.jsonArray("groups") {
            for s in g.jsonArray("slots") {
                if s.value("available").raw != nil && !s.bool("available", default: true) {
                    continue
                }
                let label = s.string("label").isEmpty ? "\(s.string("time_start")) – \(s.string("time_end"))" : s.string("label")
                if !label.trimmingCharacters(in: CharacterSet(charactersIn: " –-")).isEmpty {
                    parsed.append(label)
                }
            }
        }
        return Array(NSOrderedSet(array: parsed)) as? [String] ?? parsed
    }

    private func loadSavedAddresses() async {
        guard session.isLoggedIn else { return }
        if let obj = try? await api.get("/account/addresses") {
            let list = obj.jsonArray("addresses").isEmpty ? obj.jsonArray("data") : obj.jsonArray("addresses")
            savedAddresses = list
            if let def = list.first(where: { $0.bool("is_default") }) ?? list.first {
                selectedAddressId = def.int("id")
                city = def.string("city", default: city)
                area = def.string("area").isEmpty ? def.string("district") : def.string("area")
                building = def.string("building")
                flatVilla = def.string("flat_villa")
                street = def.string("street")
                landmark = def.string("landmark")
                let lat = def.double("latitude", default: def.double("lat", default: 0))
                let lng = def.double("longitude", default: def.double("lng", default: 0))
                if abs(lat) > 1 && abs(lng) > 1 {
                    pinnedCoordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                } else {
                    pinnedCoordinate = nil
                }
            }
        }
    }

    private func persistNewAddress() async {
        var body: [String: Any] = [
            "label": "Home",
            "city": city,
            "area": area,
            "district": area,
            "building": building,
            "buildingName": building,
            "flat_villa": flatVilla,
            "flatVilla": flatVilla,
            "street": street,
            "landmark": landmark,
            "phone": contactPhone,
            "number": contactPhone,
            "whatsapp": contactPhone
        ]
        if let coord = pinnedCoordinate {
            body["latitude"] = coord.latitude
            body["longitude"] = coord.longitude
        }
        if let saved = try? await api.post("/account/addresses", body) {
            let newId = saved.json("address").int("id", default: saved.int("id"))
            if newId > 0 { selectedAddressId = newId }
            await loadSavedAddresses()
        }
    }

    private func reverseGeocodePin(_ coord: CLLocationCoordinate2D) async {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        if let placemarks = try? await geocoder.reverseGeocodeLocation(location),
           let p = placemarks.first {
            let subLocality = p.subLocality ?? p.locality ?? ""
            if !subLocality.isEmpty && area.isEmpty {
                area = subLocality
            }
            if let thoroughfare = p.thoroughfare, !thoroughfare.isEmpty && street.isEmpty {
                street = thoroughfare
            }
        }
    }

    private func applyPromo() async {
        let code = promoInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        isValidatingPromo = true
        defer { isValidatingPromo = false }

        let reqPayload: [String: Any] = [
            "code": code,
            "coupon_code": code,
            "promo_code": code,
            "order_total": draft.subtotal,
            "subtotal": draft.subtotal,
            "subtotal_aed": draft.subtotal,
            "amount": draft.subtotal,
            "city": city,
            "payment_method": paymentMethod,
            "service_ids": draft.items.map(\.serviceId)
        ]

        // Live S1 public optional-sanctum endpoints only (zero dead 404 `/apply-coupon` or `/coupon/check` calls)
        let endpoints = [
            "/coupons/check",
            "/v1/universal/rewards/validate-promo"
        ]

        var lastErr: Error?
        for ep in endpoints {
            do {
                let root = try await api.post(ep, reqPayload)
                let obj = root.json("data").object != nil ? root.json("data") : root

                let isGiftCoupon = obj.bool("is_gift_wallet_coupon", default: root.bool("is_gift_wallet_coupon"))
                let serverSlice = Money.amount(
                    obj.value("promo_used_aed").raw
                        ?? obj.value("discount_amount").raw
                        ?? obj.value("discount_aed").raw
                        ?? root.value("promo_used_aed").raw
                        ?? root.value("discount_amount").raw
                )
                let giftRem = obj.double(
                    "promo_wallet_remaining_aed",
                    default: obj.double(
                        "promo_remaining_after_aed",
                        default: root.double("promo_wallet_remaining_aed", default: max(0, 50.0 - serverSlice))
                    )
                )
                if isGiftCoupon {
                    isGiftWalletCouponActive = true
                    draft.promoCode = code
                    draft.promoDiscount = 0
                    let computed = LipslayBookingStaffDirectory.computeGiftShareSlice(
                        subtotalAed: draft.subtotal,
                        giftBalanceAed: max(50.0, wallet.promoBalanceAed),
                        city: city
                    )
                    let appliedSlice = serverSlice > 0 ? serverSlice : computed.slice
                    let resolvedRem = giftRem > 0 ? giftRem : computed.remaining
                    let payableNow = obj.double(
                        "payable_now_aed",
                        default: root.double(
                            "payable_now_aed",
                            default: max(0, draft.subtotal + draft.transportFee - appliedSlice)
                        )
                    )
                    if resolvedRem > 0 {
                        wallet.promoBalanceAed = resolvedRem
                        wallet.bonusBalance = resolvedRem
                    }
                    let bannerMsg = obj.string(
                        "message",
                        default: root.string(
                            "message",
                            default: "🎁 \(code) applied! -AED \(Money.format(appliedSlice)) (12.5%) cut now · Remaining Gift Balance: AED \(Money.format(resolvedRem))"
                        )
                    )
                    liveQuote = LiveCheckoutQuote(
                        subtotalAed: draft.subtotal,
                        promoUsedAed: appliedSlice,
                        promoRemainingAfterAed: resolvedRem,
                        couponDiscountAed: 0,
                        payableNowAed: payableNow,
                        bannerTitle: "🎁 Gift Wallet (12.5% Per Booking)",
                        bannerSubtitle: bannerMsg,
                        showBanner: true
                    )
                    promoStatusMessage = bannerMsg
                    if session.isLoggedIn {
                        await wallet.fetchBalance()
                        await refreshLiveQuote()
                    }
                    return
                }

                let disc = Money.amount(
                    obj.value("discount_amount").raw
                        ?? obj.value("discount_aed").raw
                        ?? obj.value("discount").raw
                        ?? obj.value("savings").raw
                )
                let pct = obj.double("discount_percent", default: obj.double("percent_off", default: 0))
                let resolvedDiscount = disc > 0 ? disc : (pct > 0 ? (draft.subtotal * (pct / 100.0)) : 0)
                if resolvedDiscount > 0 {
                    isGiftWalletCouponActive = false
                    draft.promoCode = code
                    draft.promoDiscount = min(draft.subtotal, resolvedDiscount)
                    promoStatusMessage = "Coupon applied! Saved AED \(Money.format(draft.promoDiscount))."
                    await refreshLiveQuote()
                    return
                } else if root.bool("valid", default: obj.bool("valid", default: false)) {
                    draft.promoCode = code
                    promoStatusMessage = obj.string("message", default: "Promo code linked!")
                    await refreshLiveQuote()
                    return
                }
            } catch {
                lastErr = error
            }
        }
        promoStatusMessage = (lastErr as? ApiError)?.message ?? "Invalid or expired promo code."
    }

    private func submitBooking() async {
        submitError = nil

        guard let normalizedPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(contactPhone.isEmpty ? session.phone : contactPhone) else {
            submitError = "Mobile number is mandatory for booking. Please enter a valid mobile number (e.g. +971 50 XXX XXXX)."
            step = 2
            return
        }
        contactPhone = normalizedPhone

        guard !LipslayBookingStaffDirectory.containsEmailLikeAddress(area),
              !LipslayBookingStaffDirectory.containsEmailLikeAddress(flatVilla) else {
            submitError = "Please enter your actual Villa / Flat / Building & Area address (not an email address)."
            step = 2
            return
        }

        if paymentMethod == "cod" {
            await finalizeOrderPost(resolvedMethod: "cod", paymentIntentId: nil, sessionId: nil, paymentMethodId: nil)
            return
        }

        if effectivePayableTotal <= 0 {
            await finalizeOrderPost(resolvedMethod: session.isLoggedIn ? "wallet" : "cod", paymentIntentId: nil, sessionId: nil, paymentMethodId: nil)
            return
        }

        if paymentMethod == "wallet" {
            guard session.isLoggedIn else {
                showGuestLoginSheet = true
                return
            }
            await wallet.fetchBalance()
            if wallet.balance >= effectivePayableTotal {
                await finalizeOrderPost(resolvedMethod: "wallet", paymentIntentId: nil, sessionId: nil, paymentMethodId: nil)
                return
            }
        }

        showUniversalCheckout = true
    }

    private func finalizeOrderPost(
        resolvedMethod: String,
        paymentIntentId: String?,
        sessionId: String?,
        paymentMethodId: String?
    ) async {
        isSubmitting = true
        submitError = nil
        defer { isSubmitting = false }

        let isPackage = LipslayBookingStaffDirectory.isLipslayPackageBooking(
            serviceNames: draft.items.map(\.name),
            initialExpertId: draft.selectedExpertId ?? 0
        )
        let resolvedExpertId: Int = {
            if let cur = draft.selectedExpertId, cur > 0 {
                let norm = LipslayBookingStaffDirectory.normalizeToUserId(cur)
                if !isPackage || LipslayBookingStaffDirectory.isOfficialPackageSpecialist(norm) {
                    return norm
                }
            }
            return LipslayBookingStaffDirectory.preferredSpecialist(
                for: draft.items.map(\.name),
                currentExpertId: draft.selectedExpertId
            ).userId
        }()

        let servicesPayload: [[String: Any]] = draft.items.map { item in
            var dict: [String: Any] = [
                "service_id": item.serviceId,
                "id": item.serviceId,
                "service_name": item.name,
                "name": item.name,
                "qty": item.quantity,
                "quantity": item.quantity,
                "unit_price": item.price,
                "price": item.price,
                "duration_minutes": item.durationMinutes,
                "duration": item.durationMinutes,
                "preferred_staff_id": resolvedExpertId
            ]
            if let optId = item.optionId, !optId.isEmpty {
                dict["option_id"] = optId
            }
            if let optLabel = item.optionLabel, !optLabel.isEmpty {
                dict["option_label"] = optLabel
                if item.optionHex != nil {
                    dict["nail_shade"] = optLabel
                }
            }
            return dict
        }

        let resolvedCoord = pinnedCoordinate ?? locationService.lastLocation?.coordinate
        let resolvedPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(contactPhone.isEmpty ? session.phone : contactPhone)
            ?? (contactPhone.isEmpty ? session.phone : contactPhone)
        let refPaths = uploadedReferencePaths
        let startsAt = LipslayBookingStaffDirectory.extractSlotStartTime(draft.selectedSlot)
        let effectiveArea = area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? city
            : area.trimmingCharacters(in: .whitespacesAndNewlines)

        // Step A: Upsert draft cart and capture cart_id (works for both Auth & Guest preview)
        var cartBody: [String: Any] = [
            "expert_id": resolvedExpertId,
            "staff_id": resolvedExpertId,
            "scheduled_date": draft.selectedDate,
            "date": draft.selectedDate,
            "starts_at": startsAt,
            "time_slot_value": draft.selectedSlot,
            "time_slot": draft.selectedSlot,
            "city": city,
            "area": effectiveArea,
            "currency": "AED",
            "items": servicesPayload,
            "timezone": "Asia/Dubai",
            "reference_images": refPaths
        ]
        if let coord = resolvedCoord {
            cartBody["lat"] = coord.latitude
            cartBody["lng"] = coord.longitude
        }

        var resolvedCartId = -1
        if let cartRes = try? await api.post("/v1/mobile/booking/cart", cartBody) {
            let cid = cartRes.json("cart").int("id", default: cartRes.int("cart_id", default: -1))
            if cid > 0 { resolvedCartId = cid }
        }

        var payload: [String: Any] = [
            "services": servicesPayload,
            "items": servicesPayload,
            "service_ids": draft.items.map(\.serviceId),
            "total_duration": draft.totalDurationMinutes,
            "timezone": "Asia/Dubai",
            "date": draft.selectedDate,
            "booking_date": draft.selectedDate,
            "scheduled_date": draft.selectedDate,
            "starts_at": startsAt,
            "time_slot_value": draft.selectedSlot,
            "time_slot": draft.selectedSlot,
            "slot": draft.selectedSlot,
            "phone": resolvedPhone,
            "number": resolvedPhone,
            "whatsapp": resolvedPhone,
            "city": city,
            "area": effectiveArea,
            "district": effectiveArea,
            "building": building,
            "buildingName": building,
            "flat_villa": flatVilla,
            "flatVilla": flatVilla,
            "street": street,
            "landmark": landmark,
            "payment_method": resolvedMethod,
            "transport_fee": draft.transportFee,
            "notes": draft.notes,
            "order_comment": draft.notes,
            "reference_images": refPaths,
            "expert_id": resolvedExpertId,
            "staff_id": resolvedExpertId,
            "service_staff_id": resolvedExpertId,
            "source": "ios_customer_wizard"
        ]
        if resolvedCartId > 0 {
            payload["cart_id"] = resolvedCartId
        }
        if !session.name.isEmpty {
            payload["customer_name"] = session.name
        }
        if !session.email.isEmpty {
            payload["customer_email"] = session.email
        }
        if let addrId = selectedAddressId, addrId > 0 {
            payload["address_id"] = addrId
        }
        if let coord = resolvedCoord {
            payload["latitude"] = coord.latitude
            payload["longitude"] = coord.longitude
            payload["lat"] = coord.latitude
            payload["lng"] = coord.longitude
        }
        if !draft.promoCode.isEmpty {
            payload["coupon_code"] = draft.promoCode
            payload["promo_code"] = draft.promoCode
        }
        if draft.loyaltyPointsRedeemed > 0 {
            payload["redeem_points"] = draft.loyaltyPointsRedeemed
            payload["loyalty_points"] = draft.loyaltyPointsRedeemed
        }
        if let pi = paymentIntentId, !pi.isEmpty {
            payload["payment_intent_id"] = pi
            payload["stripe_payment_intent_id"] = pi
        }
        if let sid = sessionId, !sid.isEmpty {
            payload["stripe_session_id"] = sid
        }
        if let pm = paymentMethodId, !pm.isEmpty {
            payload["payment_method_id"] = pm
        }

        do {
            let res: LipslayJSON
            do {
                res = try await api.postOnce("/v1/mobile/booking/checkout", payload)
            } catch let apiErr as ApiError where apiErr.code == 404 && resolvedCartId > 0 {
                // Draft cart expired — retry inline items checkout without cart_id (matching Android BookingRepository)
                var retryPayload = payload
                retryPayload.removeValue(forKey: "cart_id")
                res = try await api.postOnce("/v1/mobile/booking/checkout", retryPayload)
            }

            // LOCK-254: Auto-activate guest booking session when backend issues guest_auth_token
            let guestToken = res.string("guest_auth_token").trimmingCharacters(in: .whitespacesAndNewlines)
            if !guestToken.isEmpty && guestToken.lowercased() != "null" && !session.isLoggedIn {
                let gUser = res.json("guest_user")
                let gId = gUser.int("id")
                let gName = gUser.string("name", default: "Lipslay Guest")
                let gEmail = gUser.string("email")
                let gPhone = gUser.string("phone", default: resolvedPhone)
                session.save(
                    token: guestToken,
                    userId: gId,
                    name: gName,
                    email: gEmail,
                    phone: gPhone,
                    role: "Customer"
                )
            }

            createdOrderCodes = Booking.collectCodes(from: res)
            draft.clear()
            referencePhotos.removeAll()
            showSuccess = true
            await wallet.fetchBalance()
            await AppEnvironment.shared.bookings.load()
        } catch {
            submitError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    static func availableOptions(for item: BookingDraftItem) -> [ServiceOption] {
        let mockJson = LipslayJSON(["id": item.serviceId, "name": item.name])
        return ServiceOption.options(for: mockJson, basePrice: item.basePrice)
    }

    static func colorFromHexString(_ hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else { return nil }
        return Color(hex: val)
    }

    static func buildNext14Days() -> [String] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let cal = Calendar.current
        let today = Date()
        return (0..<14).compactMap { offset in
            cal.date(byAdding: .day, value: offset, to: today).map { f.string(from: $0) }
        }
    }
}

// MARK: - `LOCK-153` 24-Shade Nail Polish Swatch Picker & Spa Duration Sheet

struct ServiceOptionSwatchPickerSheet: View {
    let item: BookingDraftItem
    let onSelect: (ServiceOption) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedId: String

    init(item: BookingDraftItem, onSelect: @escaping (ServiceOption) -> Void) {
        self.item = item
        self.onSelect = onSelect
        self._selectedId = State(initialValue: item.optionId ?? "")
    }

    private var options: [ServiceOption] {
        BookingWizardView.availableOptions(for: item)
    }

    private var isNailSwatch: Bool {
        options.contains(where: { $0.hexColor != nil })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.name)
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)

                    if isNailSwatch {
                        Text("Select from 24 Luxury Salon Shades")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)
                            ],
                            spacing: 12
                        ) {
                            ForEach(options) { opt in
                                let active = selectedId == opt.id
                                let swatch = opt.hexColor.flatMap { BookingWizardView.colorFromHexString($0) } ?? LipslayPalette.coral
                                Button {
                                    selectedId = opt.id
                                    onSelect(opt)
                                } label: {
                                    VStack(spacing: 6) {
                                        Circle()
                                            .fill(swatch)
                                            .frame(width: 44, height: 44)
                                            .overlay(
                                                Circle()
                                                    .stroke(active ? LipslayPalette.coral : LipslayPalette.border, lineWidth: active ? 3 : 1)
                                            )
                                            .overlay {
                                                if active {
                                                    Image(systemName: "checkmark")
                                                        .font(.caption.weight(.heavy))
                                                        .foregroundColor(opt.id == "shade_04" || opt.id == "shade_22" ? .black : .white)
                                                }
                                            }
                                        Text(opt.label)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundColor(LipslayPalette.ink)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                        if opt.priceDelta > 0 {
                                            Text("+AED \(Int(opt.priceDelta))")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundColor(LipslayPalette.coral)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity)
                                    .background(active ? LipslayPalette.coral.opacity(0.1) : LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        ForEach(options) { opt in
                            let active = selectedId == opt.id
                            let resolvedPrice = opt.overridePrice ?? (item.basePrice + opt.priceDelta)
                            Button {
                                selectedId = opt.id
                                onSelect(opt)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(opt.label)
                                            .font(.titleSmall)
                                            .foregroundColor(LipslayPalette.ink)
                                        if let mins = opt.durationMinutes {
                                            Text("\(mins) minutes doorstep treatment")
                                                .font(.caption)
                                                .foregroundColor(LipslayPalette.mute)
                                        }
                                    }
                                    Spacer()
                                    Text("AED \(Money.format(resolvedPrice))")
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.coral)
                                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(active ? LipslayPalette.coral : LipslayPalette.subtle)
                                }
                                .padding(14)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(isNailSwatch ? "24-Shade Nail Studio" : "Session Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Loyalty Points Row (`LoyaltyPointsRow` Parity)

struct LoyaltyPointsRow: View {
    let availablePoints: Int
    @Binding var isRedeemed: Bool
    let maxDiscountCap: Double
    let onChange: (Int, Double) -> Void

    var body: some View {
        let redeemableAed = min(maxDiscountCap, Double(availablePoints) * 0.10)
        if availablePoints > 0 {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .foregroundColor(LipslayPalette.atelierGoldAccent)
                    .frame(width: 34, height: 34)
                    .background(LipslayPalette.atelierGoldAccent.opacity(0.15))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Loyalty Gems: \(availablePoints) pts")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Save AED \(Money.format(redeemableAed)) on this booking")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                }
                Spacer()
                Toggle("", isOn: $isRedeemed)
                    .labelsHidden()
                    .tint(LipslayPalette.coral)
                    .onChange(of: isRedeemed) { _, on in
                        if on && redeemableAed > 0 {
                            onChange(availablePoints, redeemableAed)
                        } else {
                            onChange(0, 0)
                        }
                    }
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
    }
}

// MARK: - Interactive Doorstep Map Pin Picker Sheet

struct BookingMapPinPickerSheet: View {
    let initialCoordinate: CLLocationCoordinate2D?
    let citySlug: String
    let onConfirmPin: (CLLocationCoordinate2D, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var centerCoord: CLLocationCoordinate2D
    @State private var cameraPosition: MapCameraPosition
    @State private var resolvedAreaName: String = ""

    init(
        initialCoordinate: CLLocationCoordinate2D?,
        citySlug: String,
        onConfirmPin: @escaping (CLLocationCoordinate2D, String) -> Void
    ) {
        let start = initialCoordinate ?? ExpertsMapPanelView.cityCenter(for: citySlug)
        self.initialCoordinate = initialCoordinate
        self.citySlug = citySlug
        self.onConfirmPin = onConfirmPin
        self._centerCoord = State(initialValue: start)
        self._cameraPosition = State(initialValue: .region(
            MKCoordinateRegion(center: start, span: MKCoordinateSpan(latitudeDelta: 0.018, longitudeDelta: 0.018))
        ))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ZStack {
                    Map(position: $cameraPosition)
                        .onMapCameraChange(frequency: .onEnd) { ctx in
                            centerCoord = ctx.region.center
                            Task { await lookupArea(ctx.region.center) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 38))
                        .foregroundColor(LipslayPalette.coral)
                        .shadow(radius: 4)
                        .offset(y: -14)
                }
                .padding(.horizontal, 16)

                if !resolvedAreaName.isEmpty {
                    Label(resolvedAreaName, systemImage: "location.fill")
                        .font(.bodySmall.weight(.semibold))
                        .foregroundColor(LipslayPalette.ink)
                }

                LipslayPrimaryButton(title: "Confirm Doorstep Pin", icon: "checkmark.circle.fill") {
                    onConfirmPin(centerCoord, resolvedAreaName)
                    dismiss()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Pin Exact Doorstep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await lookupArea(centerCoord)
            }
        }
    }

    private func lookupArea(_ coord: CLLocationCoordinate2D) async {
        let geocoder = CLGeocoder()
        if let placemarks = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: coord.latitude, longitude: coord.longitude)),
           let p = placemarks.first {
            resolvedAreaName = [p.subLocality, p.locality].compactMap { $0 }.joined(separator: ", ")
        }
    }
}
