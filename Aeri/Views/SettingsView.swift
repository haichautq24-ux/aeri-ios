import SwiftUI

/// Clean categorized Settings hub — every toggle and picker is wired to real app behavior,
/// split into dedicated sub-screens so users can find any option in one tap.
struct SettingsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SessionStore.self) private var sessionStore
    @Environment(SettingsStore.self) private var settings
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var showGoogleLogin = false

    var body: some View {
        NavigationStack {
            List {
                // MARK: - Tài khoản YouTube
                if matches("tài khoản youtube đăng nhập đồng bộ lịch sử xem ảnh đại diện") {
                    Section("Tài khoản YouTube") {
                        if sessionStore.isSignedIn {
                            HStack(spacing: 12) {
                                ArtworkImage(url: sessionStore.session?.accountAvatarURL, size: 46, isCircle: true)
                                    .id(sessionStore.session?.accountAvatarURL?.absoluteString ?? "yt-avatar")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sessionStore.session?.accountName ?? "Tài khoản YouTube")
                                        .font(.headline)
                                    Text(sessionStore.isSyncingAccount
                                         ? "Đang đồng bộ ảnh & lịch sử xem..."
                                         : (sessionStore.importedHistoryCount > 0
                                            ? "Đã đồng bộ • \(sessionStore.importedHistoryCount) bài từ lịch sử xem"
                                            : "Đã kết nối tài khoản YouTube"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    Task { await sessionStore.syncAccountData(forceRefreshRecommendations: true) }
                                } label: {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(settings.accentColor)
                                }
                                .buttonStyle(.plain)
                                .disabled(sessionStore.isSyncingAccount)

                                Button("Đăng xuất", role: .destructive) {
                                    Task { await sessionStore.signOut() }
                                }
                                .font(.subheadline)
                            }
                            .padding(.vertical, 2)
                        } else {
                            Button {
                                showGoogleLogin = true
                            } label: {
                                HStack(spacing: 12) {
                                    categoryIcon("play.rectangle.fill", color: .red)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Đăng nhập bằng YouTube")
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.white)
                                        Text("Đồng bộ ảnh đại diện, lịch sử xem & đề xuất nhạc")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.08))
                }

                // MARK: - Nghe nhạc (Playback & Audio)
                let showPlayback = matches("phát nhạc tự động phát vô hạn tiếp tục phát trộn ngẫu nhiên thông minh xen kẽ crossfade autoplay shuffle")
                let showAudio = matches("âm thanh chất lượng thấp trung bình cao tiết kiệm dữ liệu 4g 5g tốc độ phát hẹn giờ ngủ")
                if showPlayback || showAudio {
                    Section("Nghe nhạc") {
                        if showPlayback {
                            NavigationLink {
                                PlaybackSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Phát nhạc",
                                    subtitle: playbackSummary,
                                    systemImage: "play.circle.fill",
                                    tint: Color(red: 0.96, green: 0.28, blue: 0.42)
                                )
                            }
                        }

                        if showAudio {
                            NavigationLink {
                                AudioSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Âm thanh",
                                    subtitle: audioSummary,
                                    systemImage: "speaker.wave.3.fill",
                                    tint: Color(red: 0.16, green: 0.58, blue: 1.0)
                                )
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.08))
                }

                // MARK: - Hiển thị (Lyrics & Appearance)
                let showLyrics = matches("lời bài hát lyrics karaoke làm mờ phát sáng độ trễ cỡ chữ")
                let showAppearance = matches("giao diện chủ đề màu nền loang màu nhấn accent hoạt ảnh tốc độ tối oled")
                if showLyrics || showAppearance {
                    Section("Hiển thị") {
                        if showLyrics {
                            NavigationLink {
                                LyricsSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Lời bài hát",
                                    subtitle: "Cỡ \(settings.lyricsFontScale.rawValue) • Độ trễ \(String(format: "%+.1fs", settings.lyricsOffsetSeconds))",
                                    systemImage: "quote.bubble.fill",
                                    tint: Color(red: 0.62, green: 0.36, blue: 0.98)
                                )
                            }
                        }

                        if showAppearance {
                            NavigationLink {
                                AppearanceSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Giao diện",
                                    subtitle: "\(settings.themeStyle.rawValue) • Màu \(settings.accentPreset.rawValue)",
                                    systemImage: "paintbrush.fill",
                                    tint: Color(red: 0.96, green: 0.56, blue: 0.18)
                                )
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.08))
                }

                // MARK: - Nội dung & Dữ liệu (Content & Storage)
                let showContent = matches("nội dung khu vực ngôn ngữ quốc gia việt nam nhạy cảm explicit")
                let showStorage = matches("lưu trữ tải xuống offline m4a dung lượng lịch sử nghe xóa lịch sử")
                if showContent || showStorage {
                    Section("Nội dung & Dữ liệu") {
                        if showContent {
                            NavigationLink {
                                ContentSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Nội dung & Khu vực",
                                    subtitle: settings.contentLocale.displayName,
                                    systemImage: "globe",
                                    tint: Color(red: 0.18, green: 0.76, blue: 0.48)
                                )
                            }
                        }

                        if showStorage {
                            NavigationLink {
                                StorageSettingsView()
                            } label: {
                                categoryRow(
                                    title: "Lưu trữ & Lịch sử",
                                    subtitle: "\(downloads.downloads.count) bài offline • \(history.entries.count) lịch sử nghe",
                                    systemImage: "internaldrive.fill",
                                    tint: Color(red: 0.45, green: 0.52, blue: 0.66)
                                )
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.08))
                }
            }
            .scrollContentBackground(.hidden)
            .aeriBackdrop(isNowPlaying: false)
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Tìm mục cài đặt...")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .sheet(isPresented: $showGoogleLogin) {
                GoogleLoginView { payload in
                    showGoogleLogin = false
                    Task { await sessionStore.completeSignIn(payload: payload) }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var playbackSummary: String {
        var parts: [String] = []
        if settings.autoplay { parts.append("Tự động phát") }
        if settings.crossfadeEnabled { parts.append("Xen kẽ \(Int(settings.crossfadeSeconds.rounded()))s") }
        return parts.isEmpty ? "Tùy chỉnh phát lại & trộn bài" : parts.joined(separator: " • ")
    }

    private var audioSummary: String {
        let qualityText = settings.isCellularDataSaverActive
            ? "Tiết kiệm 4G (Thấp)"
            : settings.audioQuality.rawValue
        if let rem = player.sleepTimerRemainingSeconds {
            return "\(qualityText) • Hẹn ngủ \(Track.formatTime(Double(rem)))"
        }
        return "\(qualityText) • Tốc độ \(String(format: "%.2g×", settings.playbackSpeed))"
    }

    private func categoryIcon(_ systemImage: String, color: Color) -> some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func categoryRow(title: String, subtitle: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            categoryIcon(systemImage, color: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func matches(_ keywords: String) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty || keywords.lowercased().contains(q)
    }
}

// MARK: - 1. Phát nhạc (Playback)

private struct PlaybackSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("Hàng đợi & Khởi động") {
                SettingsToggleRow(
                    title: "Tự động phát vô hạn",
                    subtitle: "Tự động thêm vô hạn các bài hát tương tự thể loại đang nghe khi hết danh sách phát.",
                    isOn: $settings.autoplay
                )
                SettingsToggleRow(
                    title: "Tiếp tục phát khi mở ứng dụng",
                    subtitle: "Ghi nhớ bài đang nghe và đoạn đang dừng khi đóng ứng dụng.",
                    isOn: $settings.resumeOnLaunch
                )
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Trộn bài") {
                SettingsToggleRow(
                    title: "Chỉ trộn các bài chưa phát",
                    subtitle: "Khi bật trộn trong hàng đợi, giữ nguyên các bài đã nghe phía trên.",
                    isOn: $settings.shuffleOnlyUnplayed
                )
                SettingsToggleRow(
                    title: "Phát ngẫu nhiên thông minh",
                    subtitle: "Xen thêm các bài hát tương tự vào danh sách khi bật trộn bài.",
                    isOn: $settings.smartShuffle
                )
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Chuyển bài") {
                SettingsToggleRow(
                    title: "Bài hát xen kẽ",
                    subtitle: "Giảm dần cuối bài cũ và nâng dần đầu bài tiếp theo để chuyển bài êm hơn.",
                    isOn: $settings.crossfadeEnabled
                )

                if settings.crossfadeEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Độ dài chuyển bài")
                                .font(.body)
                            Spacer()
                            Text("\(Int(settings.crossfadeSeconds.rounded())) s")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(settings.accentColor)
                        }
                        Slider(value: $settings.crossfadeSeconds, in: 1...12, step: 1)
                            .tint(settings.accentColor)
                        HStack {
                            Text("1 s").font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text("12 s").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Phát nhạc")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 2. Âm thanh (Audio)

private struct AudioSettingsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("Chất lượng phát trực tuyến") {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chất lượng âm thanh")
                            .font(.body.weight(.medium))
                        Text(settings.isCellularDataSaverActive
                             ? "Đang dùng 4G/5G với Tiết kiệm dữ liệu • Tự động hạ về mức Thấp"
                             : "\(settings.audioQuality.detailDescription) • Áp dụng cho bài tiếp theo")
                            .font(.caption)
                            .foregroundStyle(settings.isCellularDataSaverActive ? settings.accentColor : .secondary)
                    }

                    HStack(spacing: 8) {
                        ForEach(AudioQuality.allCases) { tier in
                            let selected = settings.audioQuality == tier
                            Button {
                                settings.audioQuality = tier
                            } label: {
                                Text(tier.rawValue)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(selected ? .black : .white.opacity(0.86))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        selected ? Color.white : Color.white.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 4)

                SettingsToggleRow(
                    title: "Chế độ tiết kiệm dữ liệu",
                    subtitle: "Khi dùng mạng di động (4G/5G), tự động chuyển chất lượng âm thanh về mức Thấp cho bài tiếp theo.",
                    isOn: $settings.dataSaverEnabled
                )
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Tốc độ & Hẹn giờ") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Tốc độ phát")
                        Spacer()
                        Text(String(format: "%.2f×", settings.playbackSpeed))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(settings.accentColor)
                    }
                    Slider(value: $settings.playbackSpeed, in: 0.5...2.0, step: 0.05)
                        .tint(settings.accentColor)
                        .onChange(of: settings.playbackSpeed) { _, newSpeed in
                            player.applyPlaybackSpeed(newSpeed)
                        }
                    if abs(settings.playbackSpeed - 1.0) > 0.01 {
                        Button("Đặt lại 1.00×") {
                            settings.playbackSpeed = 1.0
                            player.applyPlaybackSpeed(1.0)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(settings.accentColor)
                    }
                }
                .padding(.vertical, 4)

                Menu {
                    Button("Tắt hẹn giờ") { player.setSleepTimer(minutes: nil) }
                    Button("15 phút") { player.setSleepTimer(minutes: 15) }
                    Button("30 phút") { player.setSleepTimer(minutes: 30) }
                    Button("45 phút") { player.setSleepTimer(minutes: 45) }
                    Button("60 phút") { player.setSleepTimer(minutes: 60) }
                } label: {
                    HStack {
                        Label("Hẹn giờ ngủ", systemImage: "moon.zzz.fill")
                            .foregroundStyle(.primary)
                        Spacer()
                        if let rem = player.sleepTimerRemainingSeconds {
                            Text(Track.formatTime(Double(rem)))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(settings.accentColor)
                        } else {
                            Text("Tắt")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Âm thanh")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 3. Lời bài hát (Lyrics)

private struct LyricsSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("Hiệu ứng hiển thị") {
                SettingsToggleRow(
                    title: "Làm mờ dòng không hát",
                    subtitle: "Làm dịu nhẹ các câu chưa hát để tập trung vào câu hiện tại, vẫn dễ nhìn để bấm tua.",
                    isOn: $settings.blurInactiveLyrics
                )
                SettingsToggleRow(
                    title: "Phát sáng chữ đang hát",
                    subtitle: "Tạo hiệu ứng phát sáng theo từng chữ chạy Karaoke.",
                    isOn: $settings.lyricsWordGlow
                )
                Picker("Cỡ chữ lời bài hát", selection: $settings.lyricsFontScale) {
                    ForEach(LyricsFontScale.allCases) { scale in
                        Text(scale.rawValue).tag(scale)
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Đồng bộ thời gian") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Độ trễ lời bài hát")
                        Spacer()
                        Text(String(format: "%+.1f s", settings.lyricsOffsetSeconds))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(settings.accentColor)
                    }
                    Slider(value: $settings.lyricsOffsetSeconds, in: -5.0...5.0, step: 0.1)
                        .tint(settings.accentColor)
                    if abs(settings.lyricsOffsetSeconds) > 0.05 {
                        Button("Đặt lại 0.0 s") {
                            settings.lyricsOffsetSeconds = 0.0
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(settings.accentColor)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Lời bài hát")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. Giao diện (Appearance)

private struct AppearanceSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("Màu nền & Chủ đề") {
                SettingsToggleRow(
                    title: "Nền màu loang theo bài hát",
                    subtitle: "Tự động đồng bộ màu nền tối theo ảnh bìa bài đang phát.",
                    isOn: $settings.animatedAmbientBackground
                )

                Picker("Chủ đề", selection: $settings.themeStyle) {
                    ForEach(AppThemeStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Màu nhấn")
                            .font(.body)
                        Spacer()
                        Text(settings.accentPreset.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(AccentPreset.allCases) { preset in
                                Button {
                                    settings.accentPreset = preset
                                } label: {
                                    ZStack {
                                        if preset == .cover {
                                            Circle()
                                                .fill(
                                                    AngularGradient(
                                                        colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                                                        center: .center
                                                    )
                                                )
                                                .frame(width: 30, height: 30)
                                            Image(systemName: "sparkles")
                                                .font(.caption2.bold())
                                                .foregroundStyle(.white)
                                        } else {
                                            Circle()
                                                .fill(preset.color)
                                                .frame(width: 30, height: 30)
                                        }
                                        if settings.accentPreset == preset {
                                            Circle()
                                                .strokeBorder(.white, lineWidth: 2.5)
                                                .frame(width: 36, height: 36)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Hoạt ảnh") {
                SettingsToggleRow(
                    title: "Tắt hoạt ảnh",
                    subtitle: "Chuyển cảnh và đổi ảnh bìa tức thì, tiết kiệm pin tối đa.",
                    isOn: $settings.reduceAnimations
                )

                if !settings.reduceAnimations {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Tốc độ hoạt ảnh")
                            Spacer()
                            Text(String(format: "%.2f×", settings.animationSpeed))
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(settings.accentColor)
                        }
                        Slider(value: $settings.animationSpeed, in: 0.5...2.0, step: 0.25)
                            .tint(settings.accentColor)
                    }
                    .padding(.vertical, 4)
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Giao diện")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. Nội dung & Khu vực (Content & Region)

private struct ContentSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        List {
            Section("Lọc nội dung & Khu vực") {
                SettingsToggleRow(
                    title: "Ẩn bài hát gắn nhãn nhạy cảm (E)",
                    subtitle: "Lọc bỏ các bài hát đánh dấu E khỏi tìm kiếm, đề xuất và hàng đợi.",
                    isOn: $settings.hideExplicit
                )
                Picker("Khu vực & ngôn ngữ nhạc", selection: $settings.contentLocale) {
                    ForEach(ContentLocale.allCases) { locale in
                        Text(locale.displayName).tag(locale)
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Nội dung & Khu vực")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 6. Lưu trữ & Lịch sử (Storage & History)

private struct StorageSettingsView: View {
    @Environment(DownloadManager.self) private var downloads
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(RecommendationEngine.self) private var recommendations

    var body: some View {
        List {
            Section("Nhạc tải offline") {
                LabeledContent("Bài hát đã tải (.m4a)", value: "\(downloads.downloads.count)")
                LabeledContent(
                    "Dung lượng bộ nhớ",
                    value: ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file)
                )
            }
            .listRowBackground(Color.white.opacity(0.08))

            Section("Lịch sử nghe") {
                LabeledContent("Bài hát trong lịch sử", value: "\(history.entries.count)")
                if !history.entries.isEmpty {
                    Button("Xóa toàn bộ lịch sử nghe", role: .destructive) {
                        history.clearHistory()
                        recommendations.clearRecommendations()
                    }
                }
            }
            .listRowBackground(Color.white.opacity(0.08))
        }
        .scrollContentBackground(.hidden)
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Lưu trữ & Lịch sử")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared Toggle Row

private struct SettingsToggleRow: View {
    @Environment(SettingsStore.self) private var settings

    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        .tint(settings.accentColor)
    }
}
