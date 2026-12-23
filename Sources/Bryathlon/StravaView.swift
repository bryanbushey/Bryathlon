import SwiftUI
import TrainerCore

/// Holds the secret text field's value (no @State macro with Command Line Tools).
@MainActor
final class SecretField: ObservableObject {
    @Published var text = ""
}

/// Strava sign-in screen: one-time API app setup, then "Connect with Strava" in the browser.
struct StravaView: View {
    @ObservedObject var strava: StravaAccount
    let close: () -> Void
    @StateObject private var secret = SecretField()

    private static let orange = Color(red: 252 / 255, green: 76 / 255, blue: 2 / 255) // Strava's orange

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Strava", systemImage: "arrow.up.forward.circle.fill", close: {
                strava.cancelSignIn()
                close()
            })

            if strava.isConnected { connected } else { signIn }

            if let m = strava.message {
                Label(m, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.yellow)
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(Theme.deepBlue)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    // MARK: Connected

    private var connected: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 34)).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connected").font(Theme.title(26))
                    Text(strava.athleteName.map { "Signed in as \($0)" } ?? "Signed in to Strava")
                        .foregroundStyle(Theme.subtext)
                }
            }
            Toggle("Upload rides to Strava automatically when I save them", isOn: $strava.autoUpload)
                .toggleStyle(.switch)
            Text("Rides upload as Virtual Rides with power, heart rate, cadence, speed and distance. The .FIT file is still kept in Documents/BikeTrain/rides.")
                .font(.caption).foregroundStyle(Theme.subtext).fixedSize(horizontal: false, vertical: true)
            if let ride = RideRecorder.latestRide { latest(ride) }
            HStack {
                Button("Disconnect") { strava.disconnect() }.buttonStyle(AccentButtonStyle(prominent: false))
                Button("Forget API app") { strava.forgetApp() }.buttonStyle(AccentButtonStyle(prominent: false))
                    .help("Also remove the Client ID and Secret from this Mac")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Sends the newest saved ride by hand, for one that failed or was saved while signed out.
    private func latest(_ ride: URL) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Latest ride").font(Theme.label).foregroundStyle(Theme.glow)
                Text(RideNames.name(of: ride)).font(.callout.weight(.semibold)).lineLimit(2)
                Text(ride.lastPathComponent).font(.caption).foregroundStyle(Theme.subtext)
            }
            Spacer()
            let state = strava.uploadedFile == ride ? strava.upload : .idle
            switch state {
            case .uploading(let text):
                ProgressView().controlSize(.small)
                Text(text).font(.callout).foregroundStyle(Theme.subtext)
            case .done(let url):
                Button("View activity") { NSWorkspace.shared.open(url) }.buttonStyle(AccentButtonStyle())
            case .idle, .failed:
                if case .failed(let why) = state {
                    Text(why).font(.callout).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
                }
                Button("Upload to Strava") { strava.upload(ride, name: RideNames.name(of: ride)) }.buttonStyle(AccentButtonStyle())
            }
        }
    }

    // MARK: Sign in

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("1 · ONE-TIME SETUP ON STRAVA").font(Theme.label).foregroundStyle(Theme.glow)
                Text("Strava needs your own (free) API application for Bryathlon. Create it, then copy its Client ID and Client Secret below.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 3) {
                    step("Application Name", "Bryathlon")
                    step("Category", "Training")
                    step("Website", "http://localhost")
                    step("Authorization Callback Domain", "localhost")
                }
                .padding(10)
                .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                Button("Open Strava API settings") { strava.openAPISettings() }.buttonStyle(AccentButtonStyle(prominent: false))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()

            VStack(alignment: .leading, spacing: 10) {
                Text("2 · YOUR APP'S KEYS").font(Theme.label).foregroundStyle(Theme.glow)
                HStack {
                    Text("Client ID").frame(width: 100, alignment: .leading)
                    TextField("e.g. 123456", text: $strava.clientID).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Text("Client Secret").frame(width: 100, alignment: .leading)
                    SecureField(strava.hasSecret ? "Saved (paste to replace)" : "Paste the secret",
                                text: $secret.text)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveSecret)
                }
                Text("The secret and your sign-in are saved on this Mac only, in a file only your account can read.")
                    .font(.caption).foregroundStyle(Theme.subtext)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()

            VStack(alignment: .leading, spacing: 10) {
                Text("3 · SIGN IN").font(Theme.label).foregroundStyle(Theme.glow)
                if strava.link == .waitingForBrowser {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finish signing in on the Strava page in your browser (tick \"Upload your activities\").")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Cancel") { strava.cancelSignIn() }.buttonStyle(AccentButtonStyle(prominent: false))
                } else {
                    Button {
                        saveSecret()
                        strava.connect()
                    } label: {
                        Text("CONNECT WITH STRAVA")
                            .font(.system(size: 15, weight: .heavy))
                            .padding(.horizontal, 20).padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(Self.orange, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(strava.clientID.isEmpty || (!strava.hasSecret && secret.text.isEmpty))
                    .opacity(strava.clientID.isEmpty || (!strava.hasSecret && secret.text.isEmpty) ? 0.5 : 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private func step(_ k: String, _ v: String) -> some View {
        HStack(spacing: 6) {
            Text(k + ":").foregroundStyle(Theme.subtext)
            Text(v).font(.callout.monospaced()).textSelection(.enabled)
        }
        .font(.callout)
    }

    private func saveSecret() {
        guard !secret.text.isEmpty else { return }
        strava.setSecret(secret.text)
        secret.text = ""
    }
}
