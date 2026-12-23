import SwiftUI

struct LibraryView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SessionStore.self) private var sessionStore
    @Environment(SettingsStore.self) private var settings
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(SavedPlaylistsStore.self) private var savedPlaylists

    @State private var showLoginSheet = false
    @State private var playlists: [MediaCard] = []
    @State private var albums: [MediaCard] = []
    @State private var artists: [MediaCard] = []
    @State private var isLoading = false
    @State private var hasLoadedRemote = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Category list with Apple Music / Aeri frosted card styling
                VStack(spacing: 0) {
                    if sessionStore.isSignedIn {
                        NavigationLink {
                            LibraryCardCollectionView(title: "Danh sách phát", cards: playlists)
                        } label: {
                            categoryRow(title: "Danh sách phát", systemImage: "music.note.list", count: playlists.count)
                        }
                        Divider().background(.white.opacity(0.12)).padding(.leading, 52)

                        NavigationLink {
                            LibraryCardCollectionView(title: "Nghệ sĩ", cards: artists)
                        } label: {
                            categoryRow(title: "Nghệ sĩ", systemImage: "music.mic", count: artists.count)
                        }
                        Divider().background(.white.opacity(0.12)).padding(.leading, 52)

                        NavigationLink {
                            LibraryCardCollectionView(title: "Đĩa nhạc", cards: albums)
                        } label: {
                            categoryRow(title: "Đĩa nhạc", systemImage: "square.stack", count: albums.count)
                        }
                        Divider().background(.white.opacity(0.12)).padding(.leading, 52)
                    }

                    NavigationLink {
                        LikedTracksLibraryView()
                    } label: {
                        categoryRow(title: "Bài hát đã thích", systemImage: "heart.fill", count: player.likedTracks.count)
                    }
                    Divider().background(.white.opacity(0.12)).padding(.leading, 52)

                    NavigationLink {
                        SavedPlaylistsLibraryView()
                    } label: {
                        categoryRow(title: "Danh sách phát đã lưu", systemImage: "bookmark.fill", count: savedPlaylists.savedPlaylists.count)
                    }
                    Divider().background(.white.opacity(0.12)).padding(.leading, 52)

                    NavigationLink {
                        DownloadedTracksView()
                    } label: {
                        categoryRow(title: "Đã tải xuống (.m4a)", systemImage: "arrow.down.circle.fill", count: downloads.downloads.count)
                    }
                    Divider().background(.white.opacity(0.12)).padding(.leading, 52)

                    NavigationLink {
                        ListeningHistoryView()
                    } label: {
                        categoryRow(title: "Lịch sử nghe", systemImage: "clock.arrow.circlepath", count: history.entries.count)
                    }
                }
                .padding(.horizontal, 14)
                .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal)

                if !sessionStore.isSignedIn {
                    signInPromptCard
                        .padding(.horizontal)
                }

                let localSavedCards: [MediaCard] = savedPlaylists.savedPlaylists.map { rec in
                    MediaCard(
                        id: "saved-\(rec.id)",
                        title: rec.title,
                        subtitle: rec.subtitle.isEmpty ? "\(rec.tracks.count) bài hát" : rec.subtitle,
                        thumbnailURL: rec.highResArtworkURL,
                        isRound: false,
                        target: rec.browseTarget
                    )
                }
                let localSavedIds = Set(savedPlaylists.savedPlaylists.map(\.id))
                let remoteUnique = (playlists + albums).filter { card in
                    switch card.target {
                    case let .playlist(id), let .album(id): return !localSavedIds.contains(id)
                    default: return true
                    }
                }
                let recentCards = Array((localSavedCards + remoteUnique).prefix(12))
                if !recentCards.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Thêm gần đây")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal)

                        LazyVGrid(columns: gridColumns, spacing: 18) {
                            ForEach(recentCards) { card in
                                NavigationLink(value: card.target) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        GeometryReader { geo in
                                            ArtworkImage(
                                                url: card.highResArtworkURL ?? card.thumbnailURL,
                                                size: geo.size.width,
                                                cornerRadius: 12,
                                                isCircle: card.isRound
                                            )
                                        }
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(card.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if !card.subtitle.isEmpty {
                                            Text(card.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.65))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else if !downloads.downloads.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Tải xuống gần đây")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal)

                        LazyVGrid(columns: gridColumns, spacing: 18) {
                            ForEach(downloads.downloads.prefix(10)) { item in
                                Button {
                                    player.play(track: item.track, inQueue: downloads.downloads.map(\.track))
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        GeometryReader { geo in
                                            ArtworkImage(
                                                url: item.track.highResArtworkURL ?? item.track.thumbnailURL,
                                                size: geo.size.width,
                                                cornerRadius: 12
                                            )
                                        }
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(item.track.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(item.track.artistLine)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.65))
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else if isLoading {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 30)
                }
            }
            .padding(.vertical, 12)
        }
        .aeriBackdrop()
        .navigationTitle("Thư viện")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AeriToolbarButtons()
            }
        }
        .refreshable {
            await loadLibrary()
        }
        .sheet(isPresented: $showLoginSheet) {
            GoogleLoginView { payload in
                showLoginSheet = false
                Task {
                    await sessionStore.completeSignIn(payload: payload)
                    await loadLibrary()
                }
            }
        }
        .task(id: sessionStore.isSignedIn) {
            if sessionStore.isSignedIn {
                guard !hasLoadedRemote else { return }
                await loadLibrary()
                hasLoadedRemote = true
            } else {
                playlists = []
                albums = []
                artists = []
                hasLoadedRemote = false
            }
        }
    }

    private func categoryRow(title: String, systemImage: String, count: Int?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(settings.accentColor)
                .frame(width: 28)

            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(.white)

            Spacer()

            if let count, count > 0 {
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var signInPromptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Đồng bộ Tài khoản YouTube")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Đăng nhập YouTube để đồng bộ ảnh đại diện, trích xuất lịch sử xem và tự động đề xuất nhạc chuẩn gu ngay lập tức.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.72))
            Button {
                showLoginSheet = true
            } label: {
                Text("Đăng nhập với YouTube")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(settings.accentColor)
        }
        .padding(16)
        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func loadLibrary() async {
        guard sessionStore.isSignedIn else { return }
        isLoading = true
        async let p = try? InnerTubeClient.shared.fetchSavedPlaylists()
        async let a = try? InnerTubeClient.shared.fetchSavedAlbums()
        async let ar = try? InnerTubeClient.shared.fetchSubscribedArtists()

        playlists = await p ?? []
        albums = await a ?? []
        artists = await ar ?? []
        isLoading = false
    }
}

private struct LibraryCardCollectionView: View {
    let title: String
    let cards: [MediaCard]

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            if cards.isEmpty {
                ContentUnavailableView("Chưa có \(title)", systemImage: "music.note.list")
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(cards) { card in
                        NavigationLink(value: card.target) {
                            VStack(alignment: card.isRound ? .center : .leading, spacing: 6) {
                                GeometryReader { geo in
                                    ArtworkImage(
                                        url: card.highResArtworkURL ?? card.thumbnailURL,
                                        size: geo.size.width,
                                        cornerRadius: 12,
                                        isCircle: card.isRound
                                    )
                                }
                                .aspectRatio(1, contentMode: .fit)

                                Text(card.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if !card.subtitle.isEmpty {
                                    Text(card.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.65))
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
        .aeriBackdrop()
        .navigationTitle(title)
    }
}

private struct SavedPlaylistsLibraryView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SavedPlaylistsStore.self) private var savedPlaylists

    var body: some View {
        List {
            if savedPlaylists.savedPlaylists.isEmpty {
                ContentUnavailableView(
                    "Chưa có danh sách phát đã lưu",
                    systemImage: "bookmark",
                    description: Text("Mở bất kỳ playlist, album hoặc Mix nào rồi bấm \"Lưu vào thư viện\" để lưu lại tại đây.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(savedPlaylists.savedPlaylists) { record in
                    NavigationLink(value: record.browseTarget) {
                        HStack(spacing: 12) {
                            ArtworkImage(url: record.highResArtworkURL, size: 54, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(record.title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text("\(record.typeBadge) • \(record.tracks.count) bài hát")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                                    .lineLimit(1)
                            }
                            Spacer()
                            if !record.tracks.isEmpty {
                                Button {
                                    player.playQueue(record.tracks, startAt: 0, sourcePlaylist: record)
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.white.opacity(0.88))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                    .swipeActions(edge: .trailing) {
                        Button("Bỏ lưu", role: .destructive) {
                            Task { await savedPlaylists.toggleSave(record) }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .aeriBackdrop()
        .navigationTitle("Danh sách phát đã lưu")
    }
}

private struct LikedTracksLibraryView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        List {
            if !player.likedTracks.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            player.playQueue(player.likedTracks, startAt: 0, shuffle: false)
                        } label: {
                            Label("Phát", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.playQueue(player.likedTracks, startAt: 0, shuffle: true)
                        } label: {
                            Label("Trộn bài", systemImage: "shuffle")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                Section("Bài hát đã thích (\(player.likedTracks.count))") {
                    ForEach(Array(player.likedTracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(track: track) {
                            player.playQueue(player.likedTracks, startAt: idx)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                        .swipeActions(edge: .trailing) {
                            Button("Bỏ thích", role: .destructive) {
                                Task { await player.toggleLike(track) }
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Chưa có bài hát đã thích",
                    systemImage: "heart",
                    description: Text("Bấm nút tim hoặc vuốt bài hát trong hàng chờ để lưu vào Bài hát đã thích.")
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .aeriBackdrop()
        .navigationTitle("Bài hát đã thích")
    }
}

private struct DownloadedTracksView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        List {
            if !downloads.downloads.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            player.playQueue(downloads.downloads.map(\.track), startAt: 0, shuffle: false)
                        } label: {
                            Label("Phát", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.playQueue(downloads.downloads.map(\.track), startAt: 0, shuffle: true)
                        } label: {
                            Label("Trộn bài", systemImage: "shuffle")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(downloads.downloads) { entry in
                        TrackRowView(track: entry.track) {
                            player.play(track: entry.track, inQueue: downloads.downloads.map(\.track))
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                        .swipeActions(edge: .trailing) {
                            Button("Xóa", role: .destructive) {
                                downloads.removeDownload(videoId: entry.track.id)
                            }
                        }
                    }
                } footer: {
                    Text("\(downloads.downloads.count) bài hát • \(ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file))")
                }
            } else {
                ContentUnavailableView(
                    "Chưa có bài hát offline",
                    systemImage: "arrow.down.circle",
                    description: Text("Chọn ••• ở bất kỳ bài hát nào để tải định dạng .m4a nghe không cần mạng.")
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .aeriBackdrop()
        .navigationTitle("Đã tải xuống")
    }
}

private struct ListeningHistoryView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        List {
            if !history.entries.isEmpty {
                Section {
                    let topGenres = history.topGenres(limit: 5)
                    if !topGenres.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(topGenres, id: \.genre.id) { item in
                                    Label(item.genre.rawValue, systemImage: item.genre.symbolName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            LinearGradient(
                                                colors: item.genre.gradientColors,
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ),
                                            in: Capsule()
                                        )
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }

                    HStack(spacing: 12) {
                        Button {
                            player.playQueue(history.recentTracks(limit: 40), startAt: 0, shuffle: false)
                        } label: {
                            Label("Phát gần đây", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.playQueue(history.recentTracks(limit: 40), startAt: 0, shuffle: true)
                        } label: {
                            Label("Trộn bài", systemImage: "shuffle")
                                .font(.headline)
                                .foregroundStyle(settings.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(settings.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                Section("Bài hát đã nghe (\(history.entries.count))") {
                    ForEach(history.entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            TrackRowView(track: entry.track) {
                                player.play(track: entry.track, inQueue: history.recentTracks(limit: 40))
                            }
                            HStack(spacing: 6) {
                                Text("\(entry.playCount) lượt nghe")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                ForEach(entry.genres) { genre in
                                    Text(genre.rawValue)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.12), in: Capsule())
                                }
                            }
                            .padding(.leading, 60)
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                        .swipeActions(edge: .trailing) {
                            Button("Xóa", role: .destructive) {
                                history.removeEntry(videoId: entry.track.id)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Chưa có lịch sử nghe",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Hãy nghe vài bài hát để Vybe tự động học gu nhạc và tạo các Mix V-Pop, Ballad, Anime/OST riêng cho bạn.")
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .aeriBackdrop()
        .navigationTitle("Lịch sử nghe")
        .toolbar {
            if !history.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xóa tất cả", role: .destructive) {
                        history.clearHistory()
                    }
                    .font(.subheadline)
                }
            }
        }
    }
}
