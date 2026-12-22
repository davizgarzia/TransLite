import SwiftUI
import ServiceManagement
#if !SETAPP
import Sparkle
#endif

/// Main SwiftUI view for the menubar popover
struct PopoverView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showingAPIKeyHelp = false
    @State private var addingKeyFor: APIProvider? = nil
    @State private var showingApiKeySteps = false
    @State private var showingApiKeysSection = false
    @State private var showingShortcutConfig = false
    @State private var hotkeyLetter: String = "T"

    private let cardPadding: CGFloat = 8
    private let cardCornerRadius: CGFloat = 12
    private let contentSpacing: CGFloat = 8

    private var isLicensed: Bool {
        viewModel.isLicensed
    }

    @State private var showingLicenseInput = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            switch viewModel.onboardingStep {
            case .welcome:
                onboardingWelcomeCard
                    .onAppear { viewModel.trackOnboardingStepShown() }

            case .permissions:
                onboardingPermissionsSection
                    .onAppear { viewModel.trackOnboardingStepShown() }

            case .complete:
                if let provider = addingKeyFor {
                    addApiKeyCard(for: provider)
                } else if showingShortcutConfig {
                    shortcutConfigCard
                } else {
                    #if !SETAPP
                    // Paid tiers wear the header badge instead of a plan
                    // card; only free/blocked states show it. The Setapp
                    // build has no plans, quotas or license input at all.
                    if viewModel.licenseKind == nil {
                        planSection
                    }
                    #endif

                    VStack(spacing: contentSpacing) {
                        translationCard
                        settingsCard

                        // BYOK configuration only makes sense with a
                        // license; free users never see it
                        if viewModel.canConfigureBYOK {
                            keysCard
                        }
                    }
                    // Missing license only gates BYOK; free keeps working
                    .opacity(byokBlocked ? 0.5 : 1.0)
                    .disabled(byokBlocked)
                }
            }

            if !viewModel.statusMessage.isEmpty {
                statusSection
            }

            footerSection
        }
        .padding(14)
        .frame(width: 280)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            viewModel.refreshAccessibilityStatus()
            viewModel.refreshLicenseStatus()
            viewModel.checkLicense()
            hotkeyLetter = String(HotkeyManager.character(for: viewModel.hotkeyKeyCode) ?? "T")
            #if !LICENSE_SANDBOX
            if viewModel.autoPasteEnabled && !viewModel.hasAccessibilityPermission {
                viewModel.startPermissionPolling()
            }
            #endif
        }
        .onDisappear {
            viewModel.stopPermissionPolling()
        }
        .onChange(of: viewModel.autoPasteEnabled) { newValue in
            if newValue && !viewModel.hasAccessibilityPermission {
                viewModel.startPermissionPolling()
            } else if !newValue {
                viewModel.stopPermissionPolling()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image("TransLiteIcon")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 15)

            #if LICENSE_SANDBOX
            Text("TransLite Test")
                .font(.system(size: 13, weight: .semibold))
            #else
            Text("TransLite")
                .font(.system(size: 13, weight: .semibold))
            #endif

            // Each paid tier wears its own badge
            if let badge = headerBadge {
                Text(badge)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15))
                    .cornerRadius(4)
            }

            Spacer()

            Button {
                showingShortcutConfig = true
            } label: {
                HStack(spacing: 3) {
                    Text(viewModel.hotkeyDisplayString)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(3)

                    if !viewModel.autoPasteEnabled {
                        Text("+")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary.opacity(0.5))
                        Text("⌘V")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color(NSColor.controlBackgroundColor))
                            .cornerRadius(3)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// Badge label next to the app name. Review feedback: Setapp apps are
    /// fully unlocked by definition, so no badge is shown there — tiers only
    /// exist in the direct build.
    private var headerBadge: String? {
        #if SETAPP
        return nil
        #else
        return viewModel.licenseKind.map { $0 == .pro ? "PRO" : "LIFETIME" }
        #endif
    }

    // MARK: - Plan Section

    /// True only when BYOK is actually blocked: keys configured but no
    /// license. Free-tier users are never in a blocked state.
    private var byokBlocked: Bool {
        !isLicensed && !viewModel.usesFreeTier
    }

    /// Thin progress bar for the free-plan daily quota.
    private func planProgressBar(fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.3))
                    .frame(height: 4)

                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: geometry.size.width * max(0, min(1, fraction)), height: 4)
            }
        }
        .frame(height: 4)
    }

    private var planSection: some View {
        let quota = viewModel.freeLimits.dailyQuota ?? 20
        let remaining = viewModel.freeQuotaRemaining ?? quota

        return VStack(spacing: 0) {
            // Plan status section
            VStack(spacing: 8) {
                if viewModel.usesFreeTier {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Free plan")
                            .font(.system(size: 13, weight: .semibold))

                        Spacer()

                        Text("\(remaining) left today")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }

                    // Fills up as the daily quota is consumed
                    planProgressBar(fraction: Double(quota - remaining) / Double(max(quota, 1)))
                } else {
                    HStack {
                        Text("License required")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                    }
                }
            }
            .padding(10)
            .background(byokBlocked ? Color.red.opacity(0.15) : Color.accentColor.opacity(0.15))

            // License section
            VStack(spacing: 0) {
                // License row
                HStack {
                    Label("License", systemImage: "key.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Spacer()

                    if viewModel.hasStoredLicense {
                        Button("Remove license") { viewModel.deactivateLicense() }
                            .disabled(viewModel.isActivatingLicense)
                    } else if showingLicenseInput && !viewModel.licenseKeyInput.isEmpty {
                        Button("Save") {
                            viewModel.activateLicense()
                        }
                        .font(.system(size: 9, weight: .medium))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(viewModel.isActivatingLicense)
                    } else {
                        if !showingLicenseInput {
                            Menu("Upgrade") {
                                Button("Pro · €3.95/month") {
                                    viewModel.openProCheckout(yearly: false, source: "license_row")
                                }
                                Button("Pro · €29/year") {
                                    viewModel.openProCheckout(yearly: true, source: "license_row")
                                }
                                Divider()
                                Button("Lifetime · €14.95 once · Your own API key") {
                                    viewModel.openPurchasePage()
                                }
                            }
                            .fixedSize()
                            .font(.system(size: 9, weight: .medium))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Button(showingLicenseInput ? "Cancel" : "Add") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showingLicenseInput.toggle()
                                if !showingLicenseInput {
                                    viewModel.licenseKeyInput = ""
                                }
                            }
                        }
                        .font(.system(size: 9, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)

                // Expandable license input
                if showingLicenseInput && !viewModel.hasStoredLicense {
                    TextField("License key", text: $viewModel.licenseKeyInput)
                        .textFieldStyle(.plain)
                        .padding(6)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(4)
                        .font(.system(size: 10, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                }
            }
            .background(byokBlocked ? Color.red.opacity(0.1) : Color.accentColor.opacity(0.1))
        }
        .cornerRadius(cardCornerRadius)
    }

    // MARK: - Translation Card (Language + Tone + Auto-paste)

    /// Whether a target language is out of reach on the current plan
    /// (free tier only translates to the server-allowed list).
    private func isLanguageLocked(_ language: TargetLanguage) -> Bool {
        guard viewModel.usesFreeTier,
              let allowed = viewModel.freeLimits.allowedTargets else { return false }
        return !allowed.contains(language.rawValue)
    }

    private var lockedLanguageHint: String {
        return "Unlock all languages with Lifetime · €14.95 once · Your own API key"
    }

    private var translationCard: some View {
        VStack(spacing: 0) {
            // Language row
            HStack {
                Label("Translate to", systemImage: "character.bubble")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                // Menu instead of Picker so plan-locked languages can be
                // individually disabled (grayed out, not selectable)
                Menu {
                    ForEach(TargetLanguage.allCases, id: \.self) { language in
                        Button {
                            viewModel.targetLanguage = language
                        } label: {
                            if language == viewModel.targetLanguage {
                                Label(language.displayName, systemImage: "checkmark")
                            } else {
                                Text(language.displayName)
                            }
                        }
                        .disabled(isLanguageLocked(language))
                    }
                } label: {
                    Text(viewModel.targetLanguage.displayName)
                }
                .frame(width: 100)
            }
            .padding(.horizontal, cardPadding)
            .padding(.vertical, 8)

            // Upsell hint when a locked language is selected on the free plan
            if isLanguageLocked(viewModel.targetLanguage) {
                Button {
                    viewModel.openPurchasePage()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8))
                        Text(lockedLanguageHint)
                            .font(.system(size: 9))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                    .foregroundColor(.orange)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, cardPadding)
                .padding(.bottom, 8)
            }

            Divider().padding(.leading, cardPadding)

            // Tone row
            VStack(alignment: .leading, spacing: 6) {
                Label("Tone", systemImage: "text.quote")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                toneSelector
            }
            .padding(cardPadding)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    // MARK: - Settings Card

    private var settingsCard: some View {
        VStack(spacing: 0) {
            // Shortcut row
            Button {
                showingShortcutConfig = true
            } label: {
                HStack {
                    Label("Shortcut", systemImage: "command")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(viewModel.hotkeyDisplayString)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.primary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.secondary.opacity(0.5))
                }
                .padding(.horizontal, cardPadding)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, cardPadding)

            // Auto-paste row
            HStack {
                Label("Auto-paste", systemImage: "doc.on.clipboard")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                Toggle("", isOn: $viewModel.autoPasteEnabled)
                    .toggleStyle(.switch)
                    .scaleEffect(0.7, anchor: .trailing)
            }
            .padding(.horizontal, cardPadding)
            .frame(height: 36)

            // Inset warning banner while auto-paste lacks the permission
            if viewModel.autoPasteEnabled && !viewModel.hasAccessibilityPermission {
                accessibilityBanner
                    .padding([.horizontal, .bottom], 4)
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    /// Temporary warning banner nested inside the settings card, below the
    /// auto-paste row. Its corner radius is derived from the card's so the
    /// inset box nests harmonically.
    private var accessibilityBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 10))
            Text("Accessibility required")
                .font(.system(size: 10, weight: .medium))
            Spacer()
            Button {
                viewModel.openAccessibilitySettings()
            } label: {
                Text("Grant")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.15))
        .cornerRadius(cardCornerRadius)
    }

    // MARK: - Tone Selector

    private var toneSelector: some View {
        HStack(spacing: 4) {
            ForEach(TranslationTone.allCases, id: \.self) { tone in
                toneButton(for: tone)
            }
        }
    }

    private func toneButton(for tone: TranslationTone) -> some View {
        let isSelected = viewModel.translationTone == tone

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                viewModel.translationTone = tone
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tone.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(height: 16)
                Text(tone.displayName)
                    .font(.system(size: 9, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor : Color(NSColor.controlBackgroundColor))
            )
            .foregroundColor(isSelected ? .white : .secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Keys Card (Provider selector + API Keys)

    private var keysCard: some View {
        VStack(spacing: 0) {
            // Provider row
            HStack {
                Label("Provider", systemImage: "sparkles")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Spacer()

                Picker("", selection: Binding(
                    get: { viewModel.apiProvider },
                    set: { newProvider in
                        let hasKey = newProvider == .openai ? viewModel.hasAPIKey : viewModel.hasClaudeAPIKey
                        if hasKey {
                            viewModel.apiProvider = newProvider
                        } else {
                            addingKeyFor = newProvider
                        }
                    }
                )) {
                    ForEach(APIProvider.allCases, id: \.self) { provider in
                        HStack {
                            Text(provider.displayName)
                            if (provider == .openai && !viewModel.hasAPIKey) ||
                               (provider == .claude && !viewModel.hasClaudeAPIKey) {
                                Text("(No key)")
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tag(provider)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 100)
            }
            .padding(.horizontal, cardPadding)
            .frame(height: 36)

            Divider().padding(.leading, cardPadding)

            // API Keys row (collapsible)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showingApiKeysSection.toggle()
                }
            } label: {
                HStack {
                    Label("API Keys", systemImage: "key")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)

                    Spacer()

                    Image(systemName: showingApiKeysSection ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, cardPadding)
                .frame(height: 36)
            }
            .buttonStyle(.plain)

            if showingApiKeysSection {
                Divider().padding(.leading, cardPadding)

                // OpenAI API Key row
                HStack {
                    HStack(spacing: 4) {
                        Image("OpenAIIcon")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 11, height: 11)
                        Text("OpenAI Key")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                    if viewModel.hasAPIKey {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.system(size: 10))
                    }

                    Spacer()

                    if viewModel.hasAPIKey {
                        Menu {
                            Button("Test API Key") { viewModel.testOpenAIKey() }
                            Divider()
                            Button("Remove", role: .destructive) { viewModel.deleteAPIKey() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: 24)
                    } else {
                        Button("Add") {
                            addingKeyFor = .openai
                        }
                        .font(.system(size: 9, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, cardPadding)
                .frame(height: 36)

                Divider().padding(.leading, cardPadding)

                // Claude API Key row
                HStack {
                    HStack(spacing: 4) {
                        Image("ClaudeIcon")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 11, height: 11)
                        Text("Claude Key")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                    if viewModel.hasClaudeAPIKey {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                            .font(.system(size: 10))
                    }

                    Spacer()

                    if viewModel.hasClaudeAPIKey {
                        Menu {
                            Button("Test API Key") { viewModel.testClaudeKey() }
                            Divider()
                            Button("Remove", role: .destructive) { viewModel.deleteClaudeAPIKey() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: 24)
                    } else {
                        Button("Add") {
                            addingKeyFor = .claude
                        }
                        .font(.system(size: 9, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, cardPadding)
                .frame(height: 36)
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    // MARK: - Add API Key Card (full page)

    private func addApiKeyCard(for provider: APIProvider) -> some View {
        VStack(spacing: 0) {
            // Header with provider icon + close button
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 6) {
                    if provider == .openai {
                        Image("OpenAIIcon")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 28, height: 28)
                    } else {
                        Image("ClaudeIcon")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 28, height: 28)
                    }

                    Text("Add your \(provider.displayName) Key")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)

                Button {
                    viewModel.apiKeyInput = ""
                    viewModel.claudeApiKeyInput = ""
                    showingApiKeySteps = false
                    addingKeyFor = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
            }

            Divider()

            // API key input + Save + Open link + pricing
            VStack(spacing: 8) {
                if provider == .openai {
                    SecureField("sk-...", text: $viewModel.apiKeyInput)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(6)
                        .font(.system(size: 12, design: .monospaced))

                    Button {
                        viewModel.saveAPIKey()
                        if viewModel.hasAPIKey {
                            addingKeyFor = nil
                        }
                    } label: {
                        Text("Save API Key")
                            .font(.system(size: 10, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.apiKeyInput.isEmpty)

                    Button {
                        if let url = URL(string: "https://platform.openai.com/api-keys") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right.square")
                            Text("Open OpenAI")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                    }
                    .buttonStyle(.bordered)

                    Text("OpenAI charges only for usage. This app uses gpt-4o-mini. With normal use, $5 = 15,000+ translations.")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    SecureField("sk-ant-...", text: $viewModel.claudeApiKeyInput)
                        .textFieldStyle(.plain)
                        .padding(8)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(6)
                        .font(.system(size: 12, design: .monospaced))

                    Button {
                        viewModel.saveClaudeAPIKey()
                        if viewModel.hasClaudeAPIKey {
                            addingKeyFor = nil
                        }
                    } label: {
                        Text("Save API Key")
                            .font(.system(size: 10, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.claudeApiKeyInput.isEmpty)

                    Button {
                        if let url = URL(string: "https://console.anthropic.com/settings/keys") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.right.square")
                            Text("Open Anthropic")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                    }
                    .buttonStyle(.bordered)

                    Text("Anthropic charges only for usage. This app uses claude-haiku-4-5. With normal use, $5 = 10,000+ translations.")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(cardPadding + 4)

            Divider()

            // Collapsible "How to get an API key"
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showingApiKeySteps.toggle()
                    }
                } label: {
                    HStack {
                        Text("How to get an API key")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        Image(systemName: showingApiKeySteps ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, cardPadding + 4)
                    .frame(height: 32)
                }
                .buttonStyle(.plain)

                if showingApiKeySteps {
                    VStack(alignment: .leading, spacing: 6) {
                        if provider == .openai {
                            apiKeyStep(number: 1, text: "Sign in at platform.openai.com")
                            apiKeyStep(number: 2, text: "Go to API Keys section")
                            apiKeyStep(number: 3, text: "Create new secret key")
                            apiKeyStep(number: 4, text: "Copy and paste above")
                        } else {
                            apiKeyStep(number: 1, text: "Sign in at console.anthropic.com")
                            apiKeyStep(number: 2, text: "Go to API Keys section")
                            apiKeyStep(number: 3, text: "Create new key")
                            apiKeyStep(number: 4, text: "Copy and paste above")
                        }
                    }
                    .padding(.leading, cardPadding + 4)
                    .padding(.trailing, cardPadding)
                    .padding(.bottom, cardPadding)
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    // MARK: - Shortcut Configuration

    private var shortcutConfigCard: some View {
        VStack(spacing: 0) {
            // Header
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 6) {
                    Image(systemName: "command")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundColor(.primary)

                    Text("Configure Shortcut")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 12)

                Button {
                    showingShortcutConfig = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
            }

            Divider()

            // Content
            VStack(spacing: 16) {
                // Current shortcut display
                VStack(spacing: 8) {
                    Text("Current Shortcut")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    Text(viewModel.hotkeyDisplayString)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(8)
                }

                // Key selector
                VStack(spacing: 8) {
                    Text("Select a key (⌘⇧ is fixed)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)

                    TextField("", text: $hotkeyLetter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                        .frame(width: 40, height: 40)
                        .multilineTextAlignment(.center)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(8)
                        .onChange(of: hotkeyLetter) { newValue in
                            let filtered = newValue.uppercased().filter { $0.isLetter || $0.isNumber }
                            if let char = filtered.last {
                                hotkeyLetter = String(char)
                                viewModel.updateHotkeyKey(char)
                            } else if newValue.isEmpty {
                                hotkeyLetter = String(HotkeyManager.character(for: viewModel.hotkeyKeyCode) ?? "T")
                            }
                        }
                }

                // Actions list
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Translate")
                            .font(.system(size: 10))
                            .foregroundColor(.primary)
                        Spacer()
                        Text(viewModel.hotkeyDisplayString)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color(NSColor.controlBackgroundColor))
                            .cornerRadius(3)
                    }
                    HStack {
                        Text("Improve text")
                            .font(.system(size: 10))
                            .foregroundColor(.primary)
                        Spacer()
                        let key = String(HotkeyManager.character(for: viewModel.hotkeyKeyCode) ?? "T")
                        Text("⌘⇧+\(key)+\(key)")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color(NSColor.controlBackgroundColor))
                            .cornerRadius(3)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                .cornerRadius(6)

                // Done button
                Button {
                    showingShortcutConfig = false
                } label: {
                    Text("Done")
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(cardPadding + 4)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
        .onAppear {
            hotkeyLetter = String(HotkeyManager.character(for: viewModel.hotkeyKeyCode) ?? "T")
        }
    }

    // MARK: - Onboarding: Welcome

    private var onboardingWelcomeCard: some View {
        VStack(spacing: 0) {
            // Welcome header with icon
            VStack(spacing: 12) {
                Image("HappyTransLite")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)

                Text("Instant translation anywhere")
                    .font(.system(size: 14, weight: .semibold))

                Text("Select text anywhere on your Mac and translate it instantly. No tabs, no copy-paste loops — just a shortcut.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)

            Divider()

            // Features
            VStack(spacing: 10) {
                featureRow(icon: "bolt.fill", text: "Auto-paste with one shortcut")
                featureRow(icon: "desktopcomputer", text: "Works anywhere on your Mac")
                featureRow(icon: "paintbrush.fill", text: "Custom tone & any language")
            }
            .padding(.vertical, 12)
            .padding(.horizontal, cardPadding + 4)

            Divider()

            // Continue button
            Button {
                viewModel.continueFromWelcome()
            } label: {
                Text("Get Started")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
            }
            .buttonStyle(.borderedProminent)
            .padding(cardPadding + 4)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    private func featureRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(.accentColor)
                .frame(width: 20)
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(.primary)
            Spacer()
        }
    }

    // MARK: - Onboarding: Permissions

    private var onboardingPermissionsCard: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.accentColor)

                Text("Enable Auto-Paste")
                    .font(.system(size: 14, weight: .semibold))

                Text("For the best experience, allow TransLite to paste translated text automatically")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)

            Divider()

            // Shortcut preview
            VStack(spacing: 8) {
                Text("Your workflow will be:")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    VStack(spacing: 4) {
                        Image(systemName: "text.cursor")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                        Text("Select text")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }

                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary.opacity(0.5))

                    VStack(spacing: 4) {
                        Text(viewModel.hotkeyDisplayString)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.primary)
                        Text("Shortcut")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(8)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary.opacity(0.5))

                    VStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.accentColor)
                        Text("Translated")
                            .font(.system(size: 9))
                            .foregroundColor(.accentColor)
                    }
                }
            }
            .padding(.vertical, 12)

            Divider()

            // Primary action (sized like the welcome card's Get Started)
            Button {
                viewModel.enableAutoPasteWithPermissions()
            } label: {
                Text("Enable Auto-Paste")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
            }
            .buttonStyle(.borderedProminent)
            .padding(cardPadding + 4)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
        .cornerRadius(cardCornerRadius)
    }

    private var onboardingPermissionsSection: some View {
        VStack(spacing: 10) {
            onboardingPermissionsCard

            // Secondary action outside the card, centered
            Button {
                viewModel.skipAutoPaste()
            } label: {
                Text("Skip for now")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
    }

    private func shortcutBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(4)
    }

    private func apiKeyStep(number: Int, text: String) -> some View {
        HStack(spacing: 6) {
            Text("\(number)")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 14, height: 14)
                .background(Circle().fill(Color.accentColor.opacity(0.8)))
            Text(text)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Status Section

    private var statusSection: some View {
        HStack(spacing: 4) {
            Image(systemName: statusIcon)
                .foregroundColor(statusColor)
                .font(.system(size: 9))
            Text(viewModel.statusMessage)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
    }

    // MARK: - Footer Section

    private var footerSection: some View {
        HStack {
            FeedbackMenu()

            Spacer()

            #if DEBUG && !LICENSE_SANDBOX
            DebugMenu(viewModel: viewModel)
                .padding(.trailing, 8)
            #endif

            MoreOptionsMenu(viewModel: viewModel)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // MARK: - Helpers

    private var statusIcon: String {
        if viewModel.statusMessage.contains("success") ||
           viewModel.statusMessage.contains("Translated") ||
           viewModel.statusMessage.contains("saved") ||
           viewModel.statusMessage.contains("working ✓") {
            return "checkmark.circle.fill"
        } else if viewModel.statusMessage.contains("error") ||
                  viewModel.statusMessage.contains("Failed") ||
                  viewModel.statusMessage.contains("Invalid") ||
                  viewModel.statusMessage.contains("empty") {
            return "exclamationmark.circle.fill"
        } else {
            return "info.circle.fill"
        }
    }

    private var statusColor: Color {
        if viewModel.statusMessage.contains("success") ||
           viewModel.statusMessage.contains("Translated") ||
           viewModel.statusMessage.contains("saved") ||
           viewModel.statusMessage.contains("working ✓") {
            return .green
        } else if viewModel.statusMessage.contains("error") ||
                  viewModel.statusMessage.contains("Failed") ||
                  viewModel.statusMessage.contains("Invalid") ||
                  viewModel.statusMessage.contains("empty") {
            return .red
        } else {
            return .blue
        }
    }
}

// MARK: - Footer Components

private struct FeedbackMenu: View {
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = URL(string: "https://tally.so/r/D4zL25") {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 11, weight: .medium))
                Text("Feedback")
                    .font(.system(size: 10))
            }
            .foregroundColor(isHovered ? .primary : .secondary)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

#if DEBUG
private struct DebugMenu: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isHovered = false

    private var stateInfo: String {
        var keys: [String] = []
        if viewModel.hasAPIKey { keys.append("openai") }
        if viewModel.hasClaudeAPIKey { keys.append("claude") }
        let quotaLeft = viewModel.freeQuotaRemaining.map(String.init) ?? "full?"
        let quota = viewModel.freeLimits.dailyQuota.map(String.init) ?? "∞"
        return """
        Plan: \(viewModel.licenseKind?.rawValue ?? "free")
        Keys: \(keys.isEmpty ? "none" : keys.joined(separator: ", "))
        Quota left: \(quotaLeft)/\(quota)
        """
    }

    private static let cachedFreeTierDefaults = [
        "freeQuotaRemaining", "freeQuotaRemainingDay",
        "freeTierMaxChars", "freeTierDailyQuota", "freeTierTargets"
    ]

    var body: some View {
        Menu {
            Section("Current State") {
                Text(stateInfo)
                    .font(.system(size: 10, design: .monospaced))
            }

            Divider()

            Section("License") {
                Button("Fake Pro Subscription (offline)") {
                    LicenseManager.shared.debugActivateLicense(kind: .pro)
                    viewModel.refreshLicenseStatus()
                }
                Button("Fake BYOK License (offline)") {
                    LicenseManager.shared.debugActivateLicense(kind: .byok)
                    viewModel.refreshLicenseStatus()
                }
                Button("Remove License (Free plan)") {
                    LicenseManager.shared.removeLicense()
                    viewModel.refreshLicenseStatus()
                }
            }

            Divider()

            // Feeds the client-side counter (display + pre-flight check);
            // the server counter resyncs on the next real translation
            Section("Free Quota (client)") {
                Button("Set 3 Left Today") {
                    ProxyClient.shared.debugSetQuotaRemaining(3)
                    viewModel.freeQuotaRemaining = 3
                }
                Button("Set 0 Left Today") {
                    ProxyClient.shared.debugSetQuotaRemaining(0)
                    viewModel.freeQuotaRemaining = 0
                }
                Button("Reset Quota") {
                    viewModel.freeQuotaRemaining = nil
                    UserDefaults.standard.removeObject(forKey: "freeQuotaRemaining")
                    UserDefaults.standard.removeObject(forKey: "freeQuotaRemainingDay")
                }
            }

            #if SETAPP
            Divider()

            Section("Setapp") {
                Button("Check AI Credits") {
                    Task { @MainActor in
                        do {
                            let (current, max) = try await SetappAIClient.shared.creditBalances()
                            viewModel.statusMessage = "Setapp AI credits: \(current) / \(max)"
                        } catch {
                            viewModel.statusMessage = "Credits check failed: \(error.localizedDescription)"
                        }
                    }
                }
            }
            #endif

            Divider()

            Section("Onboarding") {
                Button("Reset Everything (Fresh Install)") {
                    // Delete API keys first (it sets some flags)
                    viewModel.deleteAPIKey()
                    viewModel.deleteClaudeAPIKey()

                    // Now reset all onboarding flags
                    UserDefaults.standard.set(false, forKey: "hasSeenWelcome")
                    UserDefaults.standard.set(false, forKey: "onboardingComplete")

                    // A fresh install has no license and no cached
                    // free-tier state
                    LicenseManager.shared.removeLicense()
                    for key in Self.cachedFreeTierDefaults {
                        UserDefaults.standard.removeObject(forKey: key)
                    }
                    viewModel.freeQuotaRemaining = nil
                    viewModel.refreshLicenseStatus()

                    // Force back to welcome screen
                    viewModel.onboardingStep = .welcome
                }
            }
        } label: {
            Image(systemName: "ladybug")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(isHovered ? .primary : .secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
#endif

private struct MoreOptionsMenu: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var isHovered = false
    @AppStorage("launchAtLogin") private var launchAtLogin = false

    var body: some View {
        Menu {
            Button {
                launchAtLogin.toggle()
                toggleLaunchAtLogin(launchAtLogin)
            } label: {
                HStack {
                    Text("Launch at Startup")
                    if launchAtLogin {
                        Image(systemName: "checkmark")
                    }
                }
            }
            
            Divider()
            
            Button("Follow on X") {
                if let url = URL(string: "https://x.com/davizgarzia") {
                    NSWorkspace.shared.open(url)
                }
            }
            
            Button("Visit website") {
                if let url = URL(string: "https://translite.app") {
                    NSWorkspace.shared.open(url)
                }
            }

            Divider()

            #if SETAPP
            // Setapp handles updates and billing — no tiers to speak of
            Text("Provided by Setapp")
            #elseif LICENSE_SANDBOX
            Text("Licensing Sandbox")
            #else
            Button("Check for Updates...") {
                AppDelegate.shared?.updaterController?.checkForUpdates(nil)
            }
            #endif

            if viewModel.hasStoredLicense {
                Divider()

                if viewModel.hasProPurchase {
                    Button("Manage Subscription...") {
                        viewModel.openManageSubscription()
                    }
                }

                Button("Remove License from this Mac") {
                    viewModel.deactivateLicense()
                }
            }

            Divider()

            Button("Quit TransLite") {
                NSApplication.shared.terminate(nil)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(isHovered ? .primary : .secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hovering in
            isHovered = hovering
        }
    }
    
    private func toggleLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            if enabled {
                try? SMAppService.mainApp.register()
            } else {
                try? SMAppService.mainApp.unregister()
            }
        }
    }
}

#Preview {
    PopoverView(viewModel: AppViewModel())
}
