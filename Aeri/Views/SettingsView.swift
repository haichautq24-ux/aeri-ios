import SwiftUI

/// Portrait iPhone adaptation of Aeri's Settings window (Phát nhạc, Âm thanh, Bộ chỉnh âm, Lời bài hát, Chủ đề, Nội dung, Tài khoản).
struct SettingsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SessionStore.self) private var sessionStore
    @Environment(SettingsStore.self) private var settings
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(RecommendationEngine.self) private var recommendations
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var showGoogleLogin = false

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            List {
                // MARK: - Nghe nhạc (Playback)
                if matches("phát nhạc tự động phát xen kẽ trộn ngẫu nhiên liền mạch crossfade autoplay shuffle") {
                    Section("Phát nhạc") {
                        settingToggle(
                            title: "Tự động phát vô hạn",
                            subtitle: "Tự động thêm vô hạn các bài hát tương tự với thể loại nhạc đang nghe khi hết danh sách phát.",
                            isOn: $settings.autoplay
                        )
                        settingToggle(
                            title: "Tiếp tục phát khi mở ứng dụng",
                            subtitle: "Phát tiếp bài hát cuối từ chỗ bạn đã dừng.",
                            isOn: $settings.resumeOnLaunch
                        )
                        settingToggle(
                            title: "Chỉ trộn các bài chưa phát",
                            subtitle: "Khi bật trộn trong album/hàng đợi, chỉ trộn các bài sắp tới.",
                            isOn: $settings.shuffleOnlyUnplayed
                        )
                        settingToggle(
                            title: "Phát ngẫu nhiên thông minh",
                            subtitle: "Khi phát ngẫu nhiên, bài giống bài đang phát được xen vào sau mỗi ba bài.",
                            isOn: $settings.smartShuffle
                        )
                        settingToggle(
                            title: "Phát liền mạch",
                            subtitle: "Phát các bài liên tiếp không ngắt quãng, cho album và bản live.",
                            isOn: $settings.gaplessPlayback
                        )
                        settingToggle(
                            title: "Bài hát xen kẽ",
                            subtitle: "Trộn phần cuối của mỗi bài hát vào phần đầu của bài tiếp theo.",
                            isOn: $settings.crossfadeEnabled
                        )

                        if settings.crossfadeEnabled {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("Độ dài chéo")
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

                // MARK: - Âm thanh & Bộ chỉnh âm
                if matches("âm thanh chất lượng thấp trung bình cao tiết kiệm dữ liệu 4g 5g di động bộ chỉnh âm equalizer tốc độ hẹn giờ ngủ chuẩn hóa eq") {
                    Section("Âm thanh & Bộ chỉnh âm") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Chất lượng âm thanh")
                                        .font(.body.weight(.medium))
                                    Text(settings.isCellularDataSaverActive
                                         ? "Đang bật Tiết kiệm dữ liệu (4G/5G) • Tự động hạ về mức Thấp"
                                         : "\(settings.audioQuality.detailDescription) • Áp dụng cho bài tiếp theo")
                                        .font(.caption)
                                        .foregroundStyle(settings.isCellularDataSaverActive ? settings.accentColor : .secondary)
                                }
                                Spacer()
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

                        settingToggle(
                            title: "Chế độ tiết kiệm dữ liệu",
                            subtitle: "Khi dùng dữ liệu di động (4G/5G), tự động chuyển chất lượng âm thanh về mức Thấp cho bài tiếp theo.",
                            isOn: $settings.dataSaverEnabled
                        )

                        settingToggle(
                            title: "Chuẩn hóa âm lượng",
                            subtitle: "Giữ âm lượng đồng đều hơn giữa các bài hát.",
                            isOn: $settings.normalizeVolume
                        )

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
                        }
                        .padding(.vertical, 4)

                        NavigationLink {
                            EqualizerSettingsView()
                        } label: {
                            HStack {
                                Label("Bộ chỉnh âm 10 băng tần", systemImage: "slider.vertical.3")
                                Spacer()
                                Text(settings.eqEnabled ? settings.eqPreset.rawValue : "Tắt")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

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

                // MARK: - Lời bài hát
                if matches("lời bài hát lyrics karaoke làm mờ phát sáng độ trễ cỡ chữ") {
                    Section("Lời bài hát") {
                        settingToggle(
                            title: "Làm mờ dòng không hát",
                            subtitle: "Tạo chiều sâu tập trung vào câu đang hát giống Apple Music.",
                            isOn: $settings.blurInactiveLyrics
                        )
                        settingToggle(
                            title: "Phát sáng chữ đang hát",
                            subtitle: "Hiệu ứng phát sáng trắng nổi bật theo từng chữ Karaoke.",
                            isOn: $settings.lyricsWordGlow
                        )
                        Picker("Cỡ chữ lời bài hát", selection: $settings.lyricsFontScale) {
                            ForEach(LyricsFontScale.allCases) { scale in
                                Text(scale.rawValue).tag(scale)
                            }
                        }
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
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.white.opacity(0.08))
                }

                // MARK: - Giao diện & Chủ đề
                if matches("giao diện chủ đề màu nền loang chế độ xung quanh ambient mode youtube theme accent hoạt ảnh tốc độ") {
                    Section("Giao diện & Chủ đề") {
                        settingToggle(
                            title: "Chế độ xung quanh (Ambient Mode)",
                            subtitle: "Tỏa ánh sáng màu mềm mại từ ảnh bìa bài hát khi xem chi tiết (như YouTube).",
                            isOn: $settings.ambientModeEnabled
                        )

                        settingToggle(
                            title: "Nền màu loang Liquid Glass theo bài hát",
                            subtitle: "Màu loang toàn màn hình kết hợp kính mờ Liquid Glass đồng bộ với ảnh bìa bài đang phát.",
                            isOn: $settings.animatedAmbientBackground
                        )

                        Picker("Chủ đề", selection: $settings.themeStyle) {
                            ForEach(AppThemeStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }

                        settingToggle(
                            title: "Tắt hoạt ảnh",
                            subtitle: "Chuyển cảnh và đổi bìa tức thì, tiết kiệm pin tối đa.",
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
                }

                // MARK: - Nội dung & Xếp hạng
                if matches("nội dung xếp hạng nhạy cảm explicit ngôn ngữ quốc gia việt nam") {
                    Section("Nội dung & Xếp hạng") {
                        settingToggle(
                            title: "Ẩn bài hát gắn nhãn nhạy cảm (E)",
                            subtitle: "Lọc bỏ các bài hát đánh dấu E khỏi hàng đợi và phát tự động.",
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

                // MARK: - Tài khoản YouTube & Tải xuống
                if matches("tài khoản youtube google đăng nhập lịch sử xem tải xuống offline dung lượng") {
                    Section("Tài khoản YouTube & Tải xuống") {
                        if sessionStore.isSignedIn {
                            HStack(spacing: 12) {
                                ArtworkImage(url: sessionStore.session?.accountAvatarURL, size: 44, isCircle: true)
                                    .id(sessionStore.session?.accountAvatarURL?.absoluteString ?? "yt-avatar")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sessionStore.session?.accountName ?? "Tài khoản YouTube")
                                        .font(.headline)
                                    Text(sessionStore.isSyncingAccount
                                         ? "Đang trích xuất lịch sử xem & ảnh YouTube..."
                                         : (sessionStore.importedHistoryCount > 0
                                            ? "Đã đồng bộ YouTube • \(sessionStore.importedHistoryCount) bài từ lịch sử xem"
                                            : "Đã đồng bộ tài khoản YouTube"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    Task { await sessionStore.syncAccountData(forceRefreshRecommendations: true) }
                                } label: {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.subheadline)
                                        .foregroundStyle(settings.accentColor)
                                }
                                .buttonStyle(.plain)
                                .disabled(sessionStore.isSyncingAccount)

                                Button("Đăng xuất", role: .destructive) {
                                    Task { await sessionStore.signOut() }
                                }
                                .font(.subheadline)
                            }
                        } else {
                            Button {
                                showGoogleLogin = true
                            } label: {
                                Label("Đăng nhập bằng YouTube", systemImage: "play.rectangle.fill")
                                    .foregroundStyle(settings.accentColor)
                            }
                        }

                        LabeledContent("Bài hát đã tải (.m4a)", value: "\(downloads.downloads.count)")
                        LabeledContent(
                            "Dung lượng offline",
                            value: ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file)
                        )
                        LabeledContent("Bài hát trong lịch sử nghe", value: "\(history.entries.count)")
                        if !history.entries.isEmpty {
                            Button("Xóa lịch sử nghe", role: .destructive) {
                                history.clearHistory()
                                recommendations.clearRecommendations()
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
            .searchable(text: $searchText, prompt: "Tìm trong cài đặt")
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

    private func settingToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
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

    private func matches(_ keywords: String) -> Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty || keywords.lowercased().contains(q)
    }
}

struct EqualizerSettingsView: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Toggle("Bật bộ chỉnh âm (EQ)", isOn: $settings.eqEnabled)
                    .tint(settings.accentColor)
                    .padding()
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Cấu hình có sẵn")
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EQPreset.allCases) { preset in
                                Button {
                                    settings.applyEQPreset(preset)
                                } label: {
                                    Text(preset.rawValue)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(settings.eqPreset == preset ? .white : .white.opacity(0.8))
                                        .background(
                                            settings.eqPreset == preset ? settings.accentColor : Color.white.opacity(0.12),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // 10-band EQ sliders cleanly stacked for vertical portrait iPhone
                VStack(spacing: 12) {
                    ForEach(0..<10, id: \.self) { idx in
                        HStack(spacing: 12) {
                            Text("\(SettingsStore.eqBandLabels[idx]) Hz")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .frame(width: 52, alignment: .leading)
                                .foregroundStyle(.secondary)

                            Slider(
                                value: Binding(
                                    get: { settings.eqBands.indices.contains(idx) ? settings.eqBands[idx] : 0 },
                                    set: { newVal in
                                        var copy = settings.eqBands
                                        if copy.indices.contains(idx) {
                                            copy[idx] = newVal
                                            settings.eqBands = copy
                                        }
                                    }
                                ),
                                in: -12...12,
                                step: 1
                            )
                            .tint(settings.accentColor)
                            .disabled(!settings.eqEnabled)

                            Text(String(format: "%+.0f dB", settings.eqBands.indices.contains(idx) ? settings.eqBands[idx] : 0))
                                .font(.caption.monospacedDigit())
                                .frame(width: 46, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Text("Lưu ý: Cấu hình EQ được lưu đồng bộ cùng ứng dụng. Trình phát HLS gốc của iOS (AVPlayer) không cho phép gắn bộ lọc DSP trực tiếp vào luồng mạng HLS; cấu hình này sẵn sàng cho bộ giải mã âm thanh cục bộ.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
        .aeriBackdrop(isNowPlaying: false)
        .navigationTitle("Bộ chỉnh âm")
        .navigationBarTitleDisplayMode(.inline)
    }
}
