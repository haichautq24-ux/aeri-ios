import SwiftUI
import UIKit

/// Official Spotify OAuth 2.0 PKCE login sheet with built-in Client ID input
/// and 1-tap `vybe://callback` Redirect URI copy + concise setup guide.
struct SpotifyLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let onComplete: (SpotifySession) -> Void

    @State private var clientId: String = SpotifyAuthManager.shared.savedClientId
    @State private var isAuthenticating = false
    @State private var errorMessage: String?
    @State private var copiedRedirect = false
    @State private var showGuide = true

    private let spotifyGreen = Color(red: 0.114, green: 0.725, blue: 0.329)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header emblem
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(spotifyGreen.opacity(0.18))
                                .frame(width: 72, height: 72)
                            Image(systemName: "waveform.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(spotifyGreen)
                        }
                        Text("Kết nối Spotify")
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                        Text("Đồng bộ ảnh đại diện, Bài hát đã thích, Playlist, Album, Nghệ sĩ theo dõi và thuật toán đề xuất nhạc & album từ Spotify.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    // Client ID field
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Spotify Client ID")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))

                        TextField("Dán Client ID (32 ký tự)...", text: $clientId)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.callout.monospaced())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                            }
                    }

                    // Redirect URI copy pill
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Redirect URI cần thêm trên Spotify Dashboard")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                            Text(SpotifyAuthManager.redirectURI)
                                .font(.footnote.monospaced().weight(.semibold))
                                .foregroundStyle(spotifyGreen)
                        }
                        Spacer()
                        Button {
                            UIPasteboard.general.string = SpotifyAuthManager.redirectURI
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            copiedRedirect = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(2))
                                copiedRedirect = false
                            }
                        } label: {
                            Label(copiedRedirect ? "Đã chép" : "Sao chép", systemImage: copiedRedirect ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(.white.opacity(0.92), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.48))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // Primary Spotify Sign-In button
                    Button {
                        startSpotifyOAuth()
                    } label: {
                        HStack(spacing: 10) {
                            if isAuthenticating {
                                ProgressView()
                                    .tint(.black)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                                    .font(.headline)
                            }
                            Text(isAuthenticating ? "Đang xác thực với Spotify..." : "Đăng nhập bằng Spotify")
                                .font(.headline)
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(spotifyGreen, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isAuthenticating || clientId.trimmingCharacters(in: .whitespacesAndNewlines).count < 16)
                    .opacity(clientId.trimmingCharacters(in: .whitespacesAndNewlines).count < 16 ? 0.5 : 1.0)

                    // Concise 1-minute setup guide
                    DisclosureGroup("Hướng dẫn lấy Client ID miễn phí (1 phút)", isExpanded: $showGuide) {
                        VStack(alignment: .leading, spacing: 10) {
                            guideStep(number: "1", text: "Mở developer.spotify.com/dashboard trên Safari và đăng nhập tài khoản Spotify của bạn.")
                            guideStep(number: "2", text: "Bấm \"Create app\", đặt tên bất kỳ (ví dụ: Vybe), tích chọn Web API và dán Redirect URI: vybe://callback rồi bấm Save.")
                            guideStep(number: "3", text: "Vào mục Settings của app vừa tạo, sao chép mã Client ID dán lên ô phía trên và bấm \"Đăng nhập bằng Spotify\".")
                            Text("Hỗ trợ cả Spotify Free & Premium. Âm thanh full bài được phát chất lượng cao và vẫn hỗ trợ tải .m4a offline.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.58))
                                .padding(.top, 2)
                        }
                        .padding(.top, 10)
                    }
                    .tint(.white)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(14)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding()
            }
            .aeriBackdrop(isNowPlaying: false)
            .navigationTitle("Đăng nhập Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Hủy") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func guideStep(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .foregroundStyle(.black)
                .frame(width: 20, height: 20)
                .background(spotifyGreen, in: Circle())
            Text(text)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func startSpotifyOAuth() {
        errorMessage = nil
        isAuthenticating = true
        Task {
            do {
                let session = try await SpotifyAuthManager.shared.signIn(clientId: clientId)
                isAuthenticating = false
                onComplete(session)
            } catch {
                isAuthenticating = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
