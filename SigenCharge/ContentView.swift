import AudioToolbox
import Foundation
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("autoChargeDurationMinutes") private var selectedChargeDurationMinutes = 60
    @AppStorage("sigenAppKey") private var sigenAppKey = ""
    @AppStorage("sigenAppSecret") private var sigenAppSecret = ""
    @AppStorage("sigenSystemID") private var sigenSystemID = ""
    @AppStorage("sigenRegion") private var sigenRegion = "aus"
    @AppStorage("sigenBaseURL") private var sigenBaseURLString = ""
    @AppStorage("sigenUsername") private var sigenUsername = ""
    @AppStorage("sigenPasswordEncoded") private var sigenPasswordEncoded = ""
    @AppStorage("sigenStationID") private var sigenStationIDString = ""
    @AppStorage("sigenChargePowerKW") private var sigenChargePowerKWString = "5.0"
    @AppStorage("weatherLatitude") private var weatherLatitudeString = "-37.8136"
    @AppStorage("weatherLongitude") private var weatherLongitudeString = "144.9631"

    @State private var selectedDelaySeconds = 60
    @State private var remainingSeconds = 60
    @State private var activeTimerTotalSeconds = 60
    @State private var chargeTimer: Timer?
    @State private var timerEndDate: Date?
    @State private var chargeState = ChargeState.idle
    @State private var showingTimerSetup = false
    @State private var showingChargeNowSetup = false
    @State private var showingSigenSettings = false
    @State private var batteryStatus = BatteryStatus.placeholder
    @State private var weatherStatus = WeatherStatus.placeholder
    @State private var isLoadingStatus = false
    @State private var isLoadingWeather = false
    @State private var statusMessage = "Not connected"
    @State private var connectionTestMessage = "Not tested"
    @State private var isTestingConnection = false
    @State private var showingAlarmReason = false
    @State private var lastBatteryRefreshDate: Date?
    @State private var lastWeatherRefreshDate: Date?
    @State private var lastChargingVerificationDate: Date?
    @State private var lastChargeCommandDate: Date?

    private let presets = [60, 900, 3600]
    private let maximumDelaySeconds = 35_999
    private let chargeDurationStepMinutes = 15
    private let minimumAutomaticRefreshInterval: TimeInterval = 60
    private let minimumWeatherRefreshInterval: TimeInterval = 600
    private let chargingVerificationInterval: TimeInterval = 60
    private let chargingReconcileGracePeriod: TimeInterval = 30
    private let chargingPowerThresholdKW = 0.2
    private let batteryCapacityKWh = 16.0
    private let primaryTextColor = Color(red: 0.08, green: 0.12, blue: 0.18)
    private let secondaryTextColor = Color(red: 0.36, green: 0.42, blue: 0.50)
    private let panelFill = Color.white.opacity(0.96)
    private let sectionFill = Color.white.opacity(0.68)
    private let panelRadius: CGFloat = 14
    private var sigenConfig: SigenCloudConfig {
        SigenCloudConfig(
            appKey: sigenAppKey,
            appSecret: sigenAppSecret,
            systemID: sigenSystemID,
            region: sigenRegion,
            baseURLString: sigenBaseURLString,
            username: sigenUsername,
            passwordEncoded: sigenPasswordEncoded,
            stationID: Int(sigenStationIDString.trimmingCharacters(in: .whitespacesAndNewlines)),
            chargePowerKW: Double(sigenChargePowerKWString.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 5.0
        )
    }

    private var sigenClient: SigenCloudClient {
        SigenCloudClient(config: sigenConfig)
    }

    private var weatherClient: WeatherClient {
        WeatherClient(
            latitude: Double(weatherLatitudeString.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -37.8136,
            longitude: Double(weatherLongitudeString.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 144.9631
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.78, green: 0.94, blue: 0.95),
                        Color(red: 0.91, green: 0.97, blue: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                GeometryReader { proxy in
                    let compactPhone = proxy.size.height <= 860
                    let overviewHeight = min(compactPhone ? 270 : 304, proxy.size.height * 0.33)

                    VStack(spacing: compactPhone ? 12 : 18) {
                        header(compact: compactPhone)
                        energyOverview(height: overviewHeight, compact: compactPhone)
                        Spacer(minLength: compactPhone ? 2 : 4)
                        modeCards(compact: compactPhone)
                        bottomTabs(compact: compactPhone)
                    }
                    .padding(.horizontal, compactPhone ? 16 : 20)
                    .padding(.top, compactPhone ? 8 : 16)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                }
            }
            .navigationBarHidden(true)
            .sheet(isPresented: $showingTimerSetup) {
                instantChargeTimerSheet
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showingChargeNowSetup) {
                chargeNowSheet
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showingSigenSettings) {
                sigenSettingsSheet
                    .presentationDetents([.medium])
            }
            .alert("Alarm", isPresented: $showingAlarmReason) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(alarmReasonText)
            }
            .task {
                await refreshBatteryStatus(force: true)
                await refreshWeather(force: true)
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    updateRemainingTime()
                    Task {
                        await refreshBatteryStatus()
                        await refreshWeather()
                    }
                }
            }
            .onDisappear {
                stopTicker()
            }
        }
        .preferredColorScheme(.light)
    }

    private func header(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 10) {
            HStack {
                Spacer()

                Text("Charge Sigen")
                    .font(.system(size: compact ? 27 : 29, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryTextColor)

                Spacer()

                Button {
                    showingSigenSettings = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(.cyan)
                        .frame(width: compact ? 40 : 44, height: compact ? 40 : 44)
                        .background(panelFill, in: RoundedRectangle(cornerRadius: panelRadius))
                }
                .accessibilityLabel("More")
            }

            Button {
                if systemModeText == "Alarm" {
                    showingAlarmReason = true
                }
            } label: {
                HStack(spacing: 8) {
                    Text(systemModeText)
                        .foregroundStyle(systemModeText == "Alarm" ? .red : secondaryTextColor)
                    Text("|")
                        .foregroundStyle(Color.gray.opacity(0.5))
                    Text("Grid Connected")
                        .foregroundStyle(secondaryTextColor)
                }
            }
            .font(.subheadline.weight(.bold))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(panelFill, in: RoundedRectangle(cornerRadius: panelRadius))
            .buttonStyle(.plain)
            .accessibilityLabel(systemModeText == "Alarm" ? "Alarm, tap for reason" : "Normal, grid connected")

            HStack(alignment: .center, spacing: 10) {
                headerInfoPill(
                    icon: weatherStatus.symbolName,
                    title: weatherStatus.temperatureText,
                    subtitle: weatherStatus.conditionText,
                    iconColor: .orange
                )
                Spacer()
                headerInfoPill(
                    icon: "battery.100",
                    title: kWhLeftText,
                    subtitle: socText,
                    iconColor: .cyan
                )
            }
            .padding(.top, compact ? 6 : 12)
        }
    }

    private func energyOverview(height: CGFloat, compact: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: panelRadius)
                .fill(sectionFill)
                .frame(height: height)

            VStack(spacing: compact ? 12 : 18) {
                HStack(alignment: .top) {
                    metric(powerText(batteryStatus.pvPowerKW), "SOLAR", compact: compact)
                    Spacer()
                    metric(powerText(batteryStatus.loadPowerKW), "HOME", compact: compact)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: panelRadius)
                        .fill(panelFill)
                        .frame(width: compact ? 194 : 214, height: compact ? 106 : 128)
                        .shadow(color: .cyan.opacity(0.12), radius: 12, y: 5)

                    VStack(spacing: compact ? 8 : 10) {
                        batteryGauge(compact: compact)

                        HStack {
                            Image(systemName: "sun.max.fill")
                                .foregroundStyle(.yellow)
                            Spacer()
                            Image(systemName: "bolt.fill")
                                .foregroundStyle(.mint)
                        }
                        .font(.title3)
                        .frame(width: compact ? 116 : 132)
                    }
                }

                HStack(alignment: .top) {
                    metric(powerText(batteryStatus.batteryPowerKW), "SigenStor", compact: compact)
                    Spacer()
                    gridMetric(compact: compact)
                }
            }
            .padding(compact ? 20 : 26)
        }
    }

    private func modeCards(compact: Bool) -> some View {
        HStack(spacing: compact ? 12 : 16) {
            Button {
                handleDelayedChargeTap()
            } label: {
                chargeControlCard(
                    title: "Delayed Charge",
                    subtitle: delayedChargeSubtitle,
                    icon: "timer",
                    compact: compact
                )
            }
            .buttonStyle(.plain)
            .disabled(chargeState == .charging)

            Button {
                startChargingNow()
            } label: {
                chargeControlCard(
                    title: "Charge Now",
                    subtitle: chargeNowSubtitle,
                    icon: "bolt.circle.fill",
                    compact: compact
                )
            }
            .buttonStyle(.plain)
            .disabled(chargeState == .charging)
        }
    }

    private var sigenSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("Sigenergy OpenAPI") {
                    TextField("App key", text: $sigenAppKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("App secret", text: $sigenAppSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("System ID", text: $sigenSystemID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Picker("Region", selection: $sigenRegion) {
                        ForEach(SigenCloudConfig.supportedRegions, id: \.self) { region in
                            Text(region.uppercased()).tag(region)
                        }
                    }

                    TextField("Custom base URL (optional)", text: $sigenBaseURLString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    Text("Default: \(sigenConfig.baseURLString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("mySigen Charge Control") {
                    TextField("Username", text: $sigenUsername)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)

                    SecureField("Encoded password", text: $sigenPasswordEncoded)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("Station ID", text: $sigenStationIDString)
                        .keyboardType(.numberPad)

                    TextField("Charge power kW", text: $sigenChargePowerKWString)
                        .keyboardType(.decimalPad)
                }

                Section("Weather") {
                    TextField("Latitude", text: $weatherLatitudeString)
                        .keyboardType(.numbersAndPunctuation)

                    TextField("Longitude", text: $weatherLongitudeString)
                        .keyboardType(.numbersAndPunctuation)

                    Button {
                        Task {
                            await refreshWeather(force: true)
                        }
                    } label: {
                        Label("Refresh weather", systemImage: "cloud.sun")
                    }

                    Text(isLoadingWeather ? "Refreshing..." : weatherStatus.description)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        Task {
                            await refreshBatteryStatus(force: true)
                        }
                    } label: {
                        Label("Refresh battery status", systemImage: "arrow.clockwise")
                    }
                }

                Section {
                    Text("The app now talks to Sigenergy directly. Use the same OpenAPI values and encoded mySigen password that were previously in `.env`; the Mac Python API server is no longer required.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        Task {
                            await testSigenergyConnection()
                        }
                    } label: {
                        Label("Test Sigenergy connection", systemImage: "network")
                    }
                    .disabled(isTestingConnection)

                    Text(isTestingConnection ? "Testing..." : connectionTestMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isTestingConnection ? .secondary : connectionTestColor)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Sigenergy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        showingSigenSettings = false
                    }
                }
            }
        }
    }

    private func bottomTabs(compact: Bool) -> some View {
        HStack {
            tabItem("house", "Home", true, compact: compact)
            Spacer()
            tabItem("externaldrive", "Device", false, compact: compact)
            Spacer()
            tabItem("heart", "Service", false, compact: compact)
            Spacer()
            Button {
                showingSigenSettings = true
            } label: {
                tabItem("gearshape", "Settings", false, compact: compact)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, compact ? 16 : 20)
        .padding(.vertical, compact ? 14 : 18)
        .background(panelFill, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .gray.opacity(0.10), radius: 12, y: -3)
        .padding(.bottom, compact ? 6 : 8)
    }

    private var instantChargeTimerSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .stroke(.quaternary, lineWidth: 14)

                        Circle()
                            .trim(from: 0, to: timerProgress)
                            .stroke(
                                .cyan.gradient,
                                style: StrokeStyle(lineWidth: 14, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.25), value: timerProgress)

                        VStack(spacing: 8) {
                            Text(timeText(remainingSeconds))
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.58)
                                .allowsTightening(true)
                                .frame(maxWidth: 150)

                            if chargeState != .idle {
                                Text(sheetStatusText)
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 190, height: 190)
                    .padding(.top, 10)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: presets.count), spacing: 8) {
                        ForEach(presets, id: \.self) { seconds in
                            Button {
                                setDelay(seconds)
                            } label: {
                                Text(delayTitle(seconds))
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                            .disabled(chargeState == .waiting || chargeState == .charging)
                        }
                    }

                    delayStepper(title: "Delay before charging", stepTitle: "1 min", step: 60)

                    delayStepper(title: "Adjust delay", stepTitle: "15 min", step: 900)

                    delayStepper(title: "Adjust delay", stepTitle: "1 hour", step: 3600)

                    Stepper(value: $selectedChargeDurationMinutes, in: 15...1440, step: chargeDurationStepMinutes) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Charge duration")
                                .font(.headline)
                            Text(chargeDurationTitle(selectedChargeDurationMinutes))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(chargeState == .waiting || chargeState == .charging)

                    VStack(spacing: 12) {
                        Button {
                            if chargeState == .waiting {
                                cancelTimer()
                            } else if chargeState == .charging {
                                stopChargingNow()
                            } else {
                                startTimer()
                            }
                        } label: {
                            Text(primaryTimerButtonTitle)
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)

                        if chargeState == .ready {
                            Button {
                                startCharging()
                            } label: {
                                Text("Start charging")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Delayed Charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        showingTimerSetup = false
                    }
                }
            }
        }
    }

    private var chargeNowSheet: some View {
        NavigationStack {
            Form {
                Section("Charge Now") {
                    Stepper(value: $selectedChargeDurationMinutes, in: 15...1440, step: chargeDurationStepMinutes) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Charge duration")
                                .font(.headline)
                            Text(chargeDurationTitle(selectedChargeDurationMinutes))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Charging will start immediately after confirmation.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        confirmChargeNow()
                    } label: {
                        Label("Start charging", systemImage: "bolt.circle.fill")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Cancel", role: .cancel) {
                        showingChargeNowSetup = false
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle("Charge Now")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var chargeStatusText: String {
        switch chargeState {
        case .idle:
            return ""
        case .waiting:
            return "Starts in \(timeText(remainingSeconds))"
        case .ready:
            return "Start charging"
        case .charging:
            return "Stops in \(chargeCountdownText)"
        }
    }

    private var sheetStatusText: String {
        switch chargeState {
        case .idle:
            return "Choose a delay"
        case .waiting:
            return "Waiting to charge"
        case .ready:
            return "Start charging"
        case .charging:
            return "\(chargeCountdownText) before stop"
        }
    }

    private var primaryTimerButtonTitle: String {
        switch chargeState {
        case .waiting:
            return "Cancel timer"
        case .charging:
            return "Stop now"
        default:
            return "Start timer"
        }
    }

    private var timerProgress: Double {
        guard activeTimerTotalSeconds > 0 else { return 0 }
        return Double(remainingSeconds) / Double(activeTimerTotalSeconds)
    }

    private var socText: String {
        guard let soc = batteryStatus.batterySOC else { return "SOC: --%" }
        return "SOC: \(Int(round(soc)))%"
    }

    private var kWhLeftText: String {
        guard let soc = batteryStatus.batterySOC else { return "-- kWh" }
        let kWhLeft = batteryCapacityKWh * max(0, min(100, soc)) / 100
        return String(format: "%.1f kWh", kWhLeft)
    }

    private var systemModeText: String {
        let message = statusMessage.lowercased()
        if batteryStatus.error != nil ||
            message.contains("unavailable") ||
            message.contains("failed") ||
            message.contains("error") {
            return "Alarm"
        }
        return "Normal"
    }

    private var alarmReasonText: String {
        if let error = batteryStatus.error,
           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return error
        }

        let message = statusMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty {
            return message
        }

        return "No alarm details are available."
    }

    private var connectionTestColor: Color {
        if connectionTestMessage.hasPrefix("Connected") {
            return .green
        }
        if connectionTestMessage == "Not tested" {
            return .secondary
        }
        return .red
    }

    private var gridDirectionText: String {
        guard let gridPower = batteryStatus.gridPowerKW else { return "Unknown" }
        if gridPower == 0 { return "Neutral" }
        return gridPower > 0 ? "Exporting" : "Importing"
    }

    private var batteryGaugeSegmentCount: Int {
        guard let soc = batteryStatus.batterySOC else { return 0 }
        return max(0, min(10, Int(ceil(soc / 10))))
    }

    private var batteryGaugeColor: Color {
        guard let soc = batteryStatus.batterySOC else { return .gray.opacity(0.45) }
        if soc < 20 { return .red }
        if soc < 50 { return .orange }
        return .cyan
    }

    private var delayedChargeSubtitle: String {
        switch chargeState {
        case .waiting:
            return "Starts in \(timeText(remainingSeconds))"
        case .ready:
            return "Starting now"
        case .charging:
            return "Charging"
        case .idle:
            return "Set a start delay"
        }
    }

    private var chargeNowSubtitle: String {
        switch chargeState {
        case .charging:
            return "Stops in \(chargeCountdownText)"
        case .waiting:
            return "Start immediately"
        case .ready:
            return "Start immediately"
        case .idle:
            return "Choose duration"
        }
    }

    private func metric(_ value: String, _ label: String, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font((compact ? Font.headline : Font.title3).weight(.bold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .font(.subheadline.weight(.heavy))
                .foregroundStyle(secondaryTextColor)
        }
    }

    private func gridMetric(compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(powerText(batteryStatus.gridPowerKW))
                .font((compact ? Font.headline : Font.title3).weight(.bold))
                .foregroundStyle(primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            HStack(spacing: 4) {
                Text("GRID")
                    .foregroundStyle(secondaryTextColor)
                Text("·")
                    .foregroundStyle(Color.gray.opacity(0.55))
                Text(gridDirectionText)
                    .foregroundStyle(.cyan)
            }
            .font(.subheadline.weight(.heavy))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }

    private func tabItem(_ icon: String, _ title: String, _ selected: Bool, compact: Bool = false) -> some View {
        VStack(spacing: compact ? 4 : 6) {
            Image(systemName: selected ? "\(icon).fill" : icon)
                .font(compact ? .title3 : .title2)
            Text(title)
                .font((compact ? Font.caption : Font.subheadline).weight(.bold))
        }
        .foregroundStyle(selected ? .cyan : secondaryTextColor)
    }

    private func batteryGauge(compact: Bool) -> some View {
        HStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(red: 0.66, green: 0.74, blue: 0.80), lineWidth: 2)

                HStack(spacing: 3) {
                    ForEach(0..<10, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(index < batteryGaugeSegmentCount ? batteryGaugeColor : Color.gray.opacity(0.18))
                    }
                }
                .padding(6)
            }
            .frame(width: compact ? 142 : 162, height: compact ? 40 : 46)

            RoundedRectangle(cornerRadius: 2)
                .fill(Color(red: 0.66, green: 0.74, blue: 0.80))
                .frame(width: 5, height: compact ? 18 : 22)
        }
        .shadow(color: .cyan.opacity(0.10), radius: 8, y: 4)
    }

    private func chargeControlCard(title: String, subtitle: String, icon: String, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 14) {
            Image(systemName: icon)
                .font(compact ? .title2 : .title)
                .foregroundStyle(.cyan)

            Spacer(minLength: 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font((compact ? Font.headline : Font.title3).weight(.heavy))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)

                Text(subtitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(compact ? 14 : 18)
        .frame(maxWidth: .infinity, minHeight: compact ? 128 : 146, alignment: .leading)
        .background(panelFill, in: RoundedRectangle(cornerRadius: panelRadius))
        .shadow(color: .cyan.opacity(0.12), radius: 12, y: 5)
    }

    private func headerInfoPill(icon: String, title: String, subtitle: String, iconColor: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, iconColor)
                .font(.title2)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(primaryTextColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(subtitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 58)
        .background(panelFill, in: RoundedRectangle(cornerRadius: panelRadius))
    }

    private func delayStepper(title: String, stepTitle: String, step: Int) -> some View {
        Stepper(value: $selectedDelaySeconds, in: 60...maximumDelaySeconds, step: step) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)

                Text("\(delayTitle(selectedDelaySeconds)) · \(stepTitle) steps")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(chargeState == .waiting || chargeState == .charging)
        .onChange(of: selectedDelaySeconds) { seconds in
            guard chargeState != .waiting && chargeState != .charging else { return }
            remainingSeconds = seconds
            activeTimerTotalSeconds = seconds
        }
    }

    private func handleDelayedChargeTap() {
        if chargeState == .ready {
            startCharging()
        } else {
            showingTimerSetup = true
        }
    }

    private func startChargingNow() {
        showingChargeNowSetup = true
    }

    private func confirmChargeNow() {
        if chargeState == .waiting {
            cancelTimer()
        }
        showingTimerSetup = false
        showingChargeNowSetup = false
        startCharging()
    }

    private func setDelay(_ seconds: Int) {
        selectedDelaySeconds = seconds
        remainingSeconds = seconds
        activeTimerTotalSeconds = seconds
        chargeState = .idle
    }

    private func startTimer() {
        selectedDelaySeconds = min(max(selectedDelaySeconds, 60), maximumDelaySeconds)
        remainingSeconds = selectedDelaySeconds
        activeTimerTotalSeconds = selectedDelaySeconds
        timerEndDate = Date().addingTimeInterval(TimeInterval(selectedDelaySeconds))
        chargeState = .waiting
        startTicker()
    }

    private func startTicker() {
        stopTicker()

        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            updateRemainingTime()
        }

        RunLoop.main.add(timer, forMode: .common)
        chargeTimer = timer
    }

    private func stopTicker() {
        chargeTimer?.invalidate()
        chargeTimer = nil
    }

    private func updateRemainingTime() {
        guard (chargeState == .waiting || chargeState == .charging), let timerEndDate else { return }

        remainingSeconds = max(0, Int(ceil(timerEndDate.timeIntervalSinceNow)))

        if remainingSeconds == 0 {
            if chargeState == .waiting {
                finishTimer()
            } else {
                finishChargingTimer()
            }
        } else if chargeState == .charging {
            verifyChargingStatusIfNeeded()
        }
    }

    private func cancelTimer() {
        stopTicker()
        timerEndDate = nil
        remainingSeconds = selectedDelaySeconds
        activeTimerTotalSeconds = selectedDelaySeconds
        chargeState = .idle
    }

    private func finishTimer() {
        stopTicker()
        timerEndDate = nil
        remainingSeconds = 0
        chargeState = .ready
        showingTimerSetup = false
        AudioServicesPlaySystemSound(SystemSoundID(1005))
        startCharging()
    }

    private func finishChargingTimer() {
        clearChargingCountdown(message: "Charge window ended")
        Task {
            await refreshBatteryStatus(force: true)
        }
    }

    private func clearChargingCountdown(message: String) {
        stopTicker()
        timerEndDate = nil
        remainingSeconds = selectedDelaySeconds
        activeTimerTotalSeconds = selectedDelaySeconds
        chargeState = .idle
        lastChargingVerificationDate = nil
        lastChargeCommandDate = nil
        statusMessage = message
    }

    private func startCharging() {
        Task {
            do {
                let durationMinutes = normalizedChargeDurationMinutes
                selectedChargeDurationMinutes = durationMinutes
                let response = try await sigenClient.startCharging(durationMinutes: durationMinutes)
                stopTicker()
                let chargeDurationSeconds = max(response.durationSeconds ?? 0, 60)
                activeTimerTotalSeconds = chargeDurationSeconds
                remainingSeconds = chargeDurationSeconds
                timerEndDate = Date().addingTimeInterval(TimeInterval(chargeDurationSeconds))
                chargeState = .charging
                showingTimerSetup = false
                showingChargeNowSetup = false
                lastChargeCommandDate = Date()
                lastChargingVerificationDate = nil
                statusMessage = "Charging for \(delayTitle(chargeDurationSeconds))"
                startTicker()
                await refreshBatteryStatus(force: true)
            } catch {
                chargeState = .ready
                statusMessage = "Start failed: \(error.localizedDescription)"
            }
        }
    }

    private func stopChargingNow() {
        Task {
            do {
                try await sigenClient.stopCharging()
                clearChargingCountdown(message: "Charging stopped")
                await refreshBatteryStatus(force: true)
            } catch {
                statusMessage = "Stop failed: \(error.localizedDescription)"
            }
        }
    }

    private func testSigenergyConnection() async {
        guard !isTestingConnection else { return }

        isTestingConnection = true
        connectionTestMessage = "Testing..."
        print("[ChargeSigen] Testing Sigenergy connection to \(sigenConfig.baseURLString), region=\(sigenConfig.normalizedRegion)")
        defer { isTestingConnection = false }

        do {
            let status = try await sigenClient.fetchStatus()
            batteryStatus = status
            lastBatteryRefreshDate = Date()
            let soc = status.batterySOC.map { "\(Int(round($0)))%" } ?? "unknown"
            let message = "Connected: SOC \(soc)"
            statusMessage = "Battery updated"
            connectionTestMessage = message
            print("[ChargeSigen] Sigenergy connection OK. \(message), batteryPower=\(status.batteryPowerKW.map { "\($0)kW" } ?? "unknown")")
        } catch {
            let message = "Failed: \(apiErrorText(error))"
            statusMessage = "Sigenergy unavailable: \(apiErrorText(error))"
            connectionTestMessage = message
            print("[ChargeSigen] Sigenergy connection failed. \(message)")
        }
    }

    private func refreshBatteryStatus(force: Bool = false) async {
        guard !isLoadingStatus else { return }
        if !force,
           let lastBatteryRefreshDate,
           Date().timeIntervalSince(lastBatteryRefreshDate) < minimumAutomaticRefreshInterval {
            return
        }

        isLoadingStatus = true
        defer { isLoadingStatus = false }

        do {
            batteryStatus = try await sigenClient.fetchStatus()
            lastBatteryRefreshDate = Date()
            let wasCharging = chargeState == .charging
            reconcileChargingState(with: batteryStatus)
            if wasCharging, chargeState != .charging {
                return
            }
            if batteryStatus.batterySOC == nil, let error = batteryStatus.error {
                statusMessage = error
            } else if chargeState == .charging {
                statusMessage = "Charging: \(chargeCountdownText)"
            } else {
                statusMessage = "Battery updated"
            }
        } catch {
            statusMessage = "Sigenergy unavailable: \(apiErrorText(error))"
        }
    }

    private func refreshWeather(force: Bool = false) async {
        guard !isLoadingWeather else { return }
        if !force,
           let lastWeatherRefreshDate,
           Date().timeIntervalSince(lastWeatherRefreshDate) < minimumWeatherRefreshInterval {
            return
        }

        isLoadingWeather = true
        defer { isLoadingWeather = false }

        do {
            weatherStatus = try await weatherClient.fetchCurrentWeather()
            lastWeatherRefreshDate = Date()
        } catch {
            weatherStatus = WeatherStatus(
                temperatureC: nil,
                weatherCode: nil,
                description: "Weather unavailable: \(apiErrorText(error))"
            )
        }
    }

    private func verifyChargingStatusIfNeeded() {
        guard chargeState == .charging else { return }

        let now = Date()
        if let lastChargingVerificationDate,
           now.timeIntervalSince(lastChargingVerificationDate) < chargingVerificationInterval {
            return
        }

        lastChargingVerificationDate = now
        Task {
            await refreshBatteryStatus(force: true)
        }
    }

    private func reconcileChargingState(with status: BatteryStatus) {
        guard chargeState == .charging else { return }

        if let lastChargeCommandDate,
           Date().timeIntervalSince(lastChargeCommandDate) < chargingReconcileGracePeriod {
            return
        }

        guard let batteryPower = status.batteryPowerKW else { return }
        if batteryPower < chargingPowerThresholdKW {
            clearChargingCountdown(message: "Charging stopped")
        }
    }

    private func powerText(_ value: Double?) -> String {
        guard let value else { return "-- kw" }
        return String(format: "%.2f kw", abs(value))
    }

    private func apiErrorText(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .appTransportSecurityRequiresSecureConnection:
                return "HTTP blocked by app settings"
            case .badURL:
                return "bad URL"
            case .cannotConnectToHost:
                return "cannot connect"
            case .notConnectedToInternet:
                return "offline"
            case .timedOut:
                return "timed out"
            default:
                return urlError.localizedDescription
            }
        }

        return error.localizedDescription
    }

    private func timeText(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainingSeconds = seconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, remainingSeconds)
    }

    private var normalizedChargeDurationMinutes: Int {
        let rounded = max(chargeDurationStepMinutes, selectedChargeDurationMinutes)
        return min(1440, ((rounded + chargeDurationStepMinutes - 1) / chargeDurationStepMinutes) * chargeDurationStepMinutes)
    }

    private var chargeCountdownText: String {
        if remainingSeconds <= 0 {
            return "0m left"
        }

        let minutesLeft = Int(ceil(Double(remainingSeconds) / 60.0))
        return "\(chargeDurationTitle(minutesLeft)) left"
    }

    private func chargeDurationTitle(_ minutes: Int) -> String {
        delayTitle(max(minutes, 0) * 60)
    }

    private func delayTitle(_ seconds: Int) -> String {
        let minutes = seconds / 60

        if minutes < 60 {
            return "\(minutes)m"
        }

        let hours = minutes / 60
        let extraMinutes = minutes % 60
        return extraMinutes == 0 ? "\(hours)h" : "\(hours)h \(extraMinutes)m"
    }
}

private enum ChargeState {
    case idle
    case waiting
    case ready
    case charging
}

private struct BatteryStatus: Decodable {
    let batterySOC: Double?
    let batteryPowerKW: Double?
    let pvPowerKW: Double?
    let gridPowerKW: Double?
    let loadPowerKW: Double?
    let source: String
    let error: String?

    static let placeholder = BatteryStatus(
        batterySOC: nil,
        batteryPowerKW: nil,
        pvPowerKW: nil,
        gridPowerKW: nil,
        loadPowerKW: nil,
        source: "unknown",
        error: nil
    )

    enum CodingKeys: String, CodingKey {
        case batterySOC = "battery_soc"
        case batteryPowerKW = "battery_power_kw"
        case pvPowerKW = "pv_power_kw"
        case gridPowerKW = "grid_power_kw"
        case loadPowerKW = "load_power_kw"
        case source
        case error
    }
}

private struct WeatherStatus {
    let temperatureC: Double?
    let weatherCode: Int?
    let description: String

    static let placeholder = WeatherStatus(
        temperatureC: nil,
        weatherCode: nil,
        description: "Weather not loaded"
    )

    var temperatureText: String {
        guard let temperatureC else { return "-- degC" }
        return "\(Int(round(temperatureC))) degC"
    }

    var conditionText: String {
        guard let weatherCode else { return "Weather" }

        switch weatherCode {
        case 0:
            return "Clear"
        case 1:
            return "Mostly clear"
        case 2:
            return "Partly cloudy"
        case 3:
            return "Cloudy"
        case 45, 48:
            return "Fog"
        case 51, 53, 55:
            return "Drizzle"
        case 56, 57:
            return "Freezing drizzle"
        case 61, 63, 65:
            return "Rain"
        case 66, 67:
            return "Freezing rain"
        case 71, 73, 75:
            return "Snow"
        case 77:
            return "Snow grains"
        case 80...82:
            return "Showers"
        case 85, 86:
            return "Snow showers"
        case 95:
            return "Thunderstorm"
        case 96, 99:
            return "Storm with hail"
        default:
            return "Weather"
        }
    }

    var symbolName: String {
        guard let weatherCode else { return "cloud.sun.fill" }

        switch weatherCode {
        case 0:
            return "sun.max.fill"
        case 1...3:
            return "cloud.sun.fill"
        case 45, 48:
            return "cloud.fog.fill"
        case 51...67:
            return "cloud.drizzle.fill"
        case 71...77:
            return "cloud.snow.fill"
        case 80...82:
            return "cloud.rain.fill"
        case 95...99:
            return "cloud.bolt.rain.fill"
        default:
            return "cloud.fill"
        }
    }
}

private struct WeatherClient {
    let latitude: Double
    let longitude: Double

    func fetchCurrentWeather() async throws -> WeatherStatus {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(latitude)),
            URLQueryItem(name: "longitude", value: String(longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
            URLQueryItem(name: "timezone", value: "auto")
        ]

        guard let url = components?.url else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        if let httpResponse = response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: data)
        let weather = WeatherStatus(
            temperatureC: decoded.current.temperature2m,
            weatherCode: decoded.current.weatherCode,
            description: "Open-Meteo: \(Int(round(decoded.current.temperature2m))) degC, code \(decoded.current.weatherCode)"
        )
        return weather
    }
}

private struct OpenMeteoResponse: Decodable {
    let current: CurrentWeather

    struct CurrentWeather: Decodable {
        let temperature2m: Double
        let weatherCode: Int

        enum CodingKeys: String, CodingKey {
            case temperature2m = "temperature_2m"
            case weatherCode = "weather_code"
        }
    }
}

private struct ChargeStartResponse: Decodable {
    let durationSeconds: Int?
    let durationMinutes: Int?
}

private struct SigenCloudConfig {
    let appKey: String
    let appSecret: String
    let systemID: String
    let region: String
    let baseURLString: String
    let username: String
    let passwordEncoded: String
    let stationID: Int?
    let chargePowerKW: Double

    static let supportedRegions = ["aus", "apac", "cn", "eu", "us"]

    private static let regionBaseURLs = [
        "aus": "https://api-aus.sigencloud.com",
        "apac": "https://api-apac.sigencloud.com",
        "cn": "https://api-cn.sigencloud.com",
        "eu": "https://api-eu.sigencloud.com",
        "us": "https://api-us.sigencloud.com"
    ]

    var normalizedRegion: String {
        region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var baseURL: URL? {
        URL(string: baseURLString)
    }

    var trimmedAppKey: String {
        appKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedAppSecret: String {
        appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedSystemID: String {
        systemID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedPasswordEncoded: String {
        passwordEncoded.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(
        appKey: String,
        appSecret: String,
        systemID: String,
        region: String,
        baseURLString: String,
        username: String,
        passwordEncoded: String,
        stationID: Int?,
        chargePowerKW: Double
    ) {
        let normalizedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let customBaseURL = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appKey = appKey
        self.appSecret = appSecret
        self.systemID = systemID
        self.region = normalizedRegion.isEmpty ? "aus" : normalizedRegion
        self.baseURLString = customBaseURL.isEmpty
            ? Self.regionBaseURLs[self.region, default: Self.regionBaseURLs["aus"] ?? ""]
            : customBaseURL.trimmingSuffix("/")
        self.username = username
        self.passwordEncoded = passwordEncoded
        self.stationID = stationID
        self.chargePowerKW = chargePowerKW
    }
}

private struct SigenCloudClient {
    private let config: SigenCloudConfig

    init(config: SigenCloudConfig) {
        self.config = config
    }

    func fetchStatus() async throws -> BatteryStatus {
        try requireOpenAPISettings()
        let token = try await loginOpenAPI()
        let data = try await requestData(
            method: "GET",
            path: "/openapi/systems/\(config.trimmedSystemID)/energyFlow",
            authToken: token
        )

        guard let payload = data as? [String: Any] else {
            throw SigenCloudError.server("Sigenergy energyFlow data was not an object")
        }

        return BatteryStatus(
            batterySOC: optionalDouble(payload["batterySoc"]),
            batteryPowerKW: optionalDouble(payload["batteryPower"]),
            pvPowerKW: optionalDouble(payload["pvPower"]),
            gridPowerKW: optionalDouble(payload["gridPower"]),
            loadPowerKW: optionalDouble(payload["loadPower"]),
            source: "sigenergy",
            error: nil
        )
    }

    func startCharging(durationMinutes: Int) async throws -> ChargeStartResponse {
        try requireChargeSettings()
        let accessToken = try await loginUser()
        let stationID = try await resolvedStationID(accessToken: accessToken)
        try await setManualMode(accessToken: accessToken, stationID: stationID, mode: "", durationMinutes: nil, powerKW: nil)
        try await setManualMode(
            accessToken: accessToken,
            stationID: stationID,
            mode: "0",
            durationMinutes: durationMinutes,
            powerKW: config.chargePowerKW
        )
        return ChargeStartResponse(durationSeconds: durationMinutes * 60, durationMinutes: durationMinutes)
    }

    func stopCharging() async throws {
        try requireChargeSettings()
        let accessToken = try await loginUser()
        let stationID = try await resolvedStationID(accessToken: accessToken)
        try await setManualMode(accessToken: accessToken, stationID: stationID, mode: "", durationMinutes: nil, powerKW: nil)
    }

    func onboardSystem() async throws {
        try requireOpenAPISettings()
        let token = try await loginOpenAPI()
        _ = try await requestData(
            method: "POST",
            path: "/openapi/board/onboard",
            body: [config.trimmedSystemID],
            authToken: token
        )
    }

    private func loginOpenAPI() async throws -> String {
        let authKey = Data("\(config.trimmedAppKey):\(config.trimmedAppSecret)".utf8).base64EncodedString()
        let data = try await requestData(
            method: "POST",
            path: "/openapi/auth/login/key",
            body: ["key": authKey]
        )

        guard let payload = data as? [String: Any],
              let token = payload["accessToken"] as? String,
              !token.isEmpty else {
            throw SigenCloudError.server("Sigenergy login response did not include accessToken")
        }

        return token
    }

    private func loginUser() async throws -> String {
        let data = try await requestData(
            method: "POST",
            path: "/auth/oauth/token",
            body: [
                "scope": "server",
                "grant_type": "password",
                "userDeviceId": "\(Int(Date().timeIntervalSince1970 * 1000))",
                "username": config.trimmedUsername,
                "password": config.trimmedPasswordEncoded
            ],
            authToken: "Basic c2lnZW46c2lnZW4=",
            contentType: "application/x-www-form-urlencoded",
            appHeaders: true
        )

        guard let payload = data as? [String: Any],
              let token = payload["access_token"] as? String,
              !token.isEmpty else {
            throw SigenCloudError.server("Sigenergy user login response did not include access_token")
        }

        return token
    }

    private func resolvedStationID(accessToken: String) async throws -> Int {
        if let stationID = config.stationID {
            return stationID
        }

        let data = try await requestData(
            method: "GET",
            path: "/device/owner/station/home",
            authToken: "bearer \(accessToken)",
            appHeaders: true
        )

        guard let payload = data as? [String: Any],
              let stationID = optionalInt(payload["stationId"]) else {
            throw SigenCloudError.server("Sigenergy station response did not include stationId")
        }

        return stationID
    }

    private func setManualMode(
        accessToken: String,
        stationID: Int,
        mode: String,
        durationMinutes: Int?,
        powerKW: Double?
    ) async throws {
        let payload: [String: Any] = [
            "mode": mode,
            "stationId": stationID,
            "duration": durationMinutes.map(String.init) ?? "",
            "powerLimitation": powerKW.map { String($0) } ?? "",
            "enable": mode != ""
        ]

        _ = try await requestData(
            method: "PUT",
            path: "/device/energy-profile/instant/manunal",
            body: payload,
            authToken: "bearer \(accessToken)",
            contentType: "application/json; charset=utf-8",
            appHeaders: true
        )
    }

    private func requestData(
        method: String,
        path: String,
        body: Any? = nil,
        authToken: String? = nil,
        contentType: String = "application/json",
        appHeaders: Bool = false
    ) async throws -> Any {
        guard let baseURL = config.baseURL else {
            throw URLError(.badURL)
        }

        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("auto-charge/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue(config.normalizedRegion, forHTTPHeaderField: "sigen-region")

        if appHeaders {
            for (key, value) in appHeadersForRegion(config.normalizedRegion) {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }

        if let body {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            if contentType.hasPrefix("application/x-www-form-urlencoded") {
                guard let form = body as? [String: String] else {
                    throw SigenCloudError.server("Form request body must be string keyed")
                }
                request.httpBody = formURLEncodedData(form)
            } else {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
        }

        if let authToken {
            request.setValue(authToken.contains(" ") ? authToken : "Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        let jsonObject = data.isEmpty ? [:] : try JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(httpResponse.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw SigenCloudError.server("Sigenergy HTTP \(httpResponse.statusCode): \(detail)")
        }

        return try unwrapData(jsonObject)
    }

    private func unwrapData(_ response: Any) throws -> Any {
        guard let dictionary = response as? [String: Any] else {
            return response
        }

        if let code = dictionary["code"], !isSuccessCode(code) {
            let message = dictionary["msg"] as? String ?? "\(dictionary)"
            let codeText = "\(code)"
            if codeText == "1201" {
                throw SigenCloudError.server("Sigenergy restricted realtime data. Wait a few minutes, then refresh.")
            }
            if codeText == "13001" {
                throw SigenCloudError.server("System ID not found for \(config.normalizedRegion.uppercased()). Check System ID and region.")
            }
            throw SigenCloudError.server("Sigenergy API error \(code): \(message)")
        }

        let data = dictionary["data"] ?? dictionary
        if let string = data as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = trimmed.first, first == "{" || first == "[" {
                return try JSONSerialization.jsonObject(with: Data(trimmed.utf8))
            }
        }

        return data
    }

    private func requireOpenAPISettings() throws {
        var missing = [String]()
        if config.trimmedAppKey.isEmpty { missing.append("App key") }
        if config.trimmedAppSecret.isEmpty { missing.append("App secret") }
        if config.trimmedSystemID.isEmpty { missing.append("System ID") }
        if !missing.isEmpty {
            throw SigenCloudError.configuration("Set Sigenergy \(missing.joined(separator: ", "))")
        }
    }

    private func requireChargeSettings() throws {
        try requireOpenAPISettings()
        var missing = [String]()
        if config.trimmedUsername.isEmpty { missing.append("Username") }
        if config.trimmedPasswordEncoded.isEmpty { missing.append("encoded password") }
        if !missing.isEmpty {
            throw SigenCloudError.configuration("Set mySigen \(missing.joined(separator: ", "))")
        }
    }

    private func appHeadersForRegion(_ region: String) -> [String: String] {
        let sessionID = "charge-sigen-\(Int(Date().timeIntervalSince1970 * 1000))"
        let timestamp = "\(Int(Date().timeIntervalSince1970 * 1_000_000))"
        return [
            "accept": "*/*",
            "accept-language": "en-GB,en-US;q=0.9,en;q=0.8",
            "auth-client-id": "sigen",
            "client-server": region,
            "lang": "en_US",
            "origin": "https://app-\(region).sigencloud.com",
            "referer": "https://app-\(region).sigencloud.com/",
            "sg-bui": "1",
            "sg-env": "1",
            "sg-log-id": sessionID,
            "sg-pkg": "sigen_app",
            "sg-session": sessionID,
            "sg-ts": timestamp,
            "sg-v": "3.4.0",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        ]
    }

    private func formURLEncodedData(_ body: [String: String]) -> Data {
        let encoded = body
            .map { key, value in
                "\(percentEncode(key))=\(percentEncode(value))"
            }
            .joined(separator: "&")
        return Data(encoded.utf8)
    }

    private func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":#[]@!$&'()*+,;=")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private func isSuccessCode(_ code: Any) -> Bool {
        if let intCode = code as? Int { return intCode == 0 }
        if let stringCode = code as? String { return stringCode == "0" }
        return false
    }

    private func optionalDouble(_ value: Any?) -> Double? {
        if value == nil { return nil }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? String, !value.isEmpty { return Double(value) }
        return nil
    }

    private func optionalInt(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? Double { return Int(value) }
        if let value = value as? String, !value.isEmpty { return Int(value) }
        return nil
    }
}

private enum SigenCloudError: LocalizedError {
    case configuration(String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .configuration(let message), .server(let message):
            return message
        }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        var value = self
        while value.hasSuffix(suffix) {
            value.removeLast(suffix.count)
        }
        return value
    }
}

#Preview {
    ContentView()
}
