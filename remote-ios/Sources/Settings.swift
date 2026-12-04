import SwiftUI

/// The Settings page: what's on the Mac page besides the trackpad (the strip of shortcut keys, the keys in its
/// edge, the keyboard button), how the trackpad feels, and how the Mac Pro is reached, with its own sheet a tap
/// away. The choices are kept in the phone (Prefs.swift names them), and the Mac page follows them as they change.
struct SettingsView: View {
    @EnvironmentObject var hub: Hub
    @EnvironmentObject var keyboard: KeyboardModel
    @ObservedObject var reach: Reach
    @AppStorage(Prefs.strip) private var strip = false
    @AppStorage(Prefs.modifierKeys) private var modifierKeys = true
    @AppStorage(Prefs.keyboardButton) private var keyboardButton = true
    @AppStorage(Prefs.speed) private var speed = Tracking.usual
    @AppStorage(Prefs.natural) private var natural = true
    @AppStorage(Prefs.askPassword) private var askPassword = true
    @State private var showing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Settings").font(.system(size: 32, weight: .heavy))
                ListSection(title: "On the Mac Screen") {
                    choice("Shortcut strip", "esc · Windows · Apps · Spotlight · Play", $strip)
                    ListRule()
                    choice("Modifier keys", "esc · control · option · command · shift", $modifierKeys)
                    ListRule()
                    choice("Keyboard button", nil, $keyboardButton)
                }
                ListSection(title: "Trackpad") {
                    tracking
                    ListRule()
                    choice("Natural scrolling", nil, $natural)
                }
                ListSection(title: "Mac Pro") {
                    connection
                    ListRule()
                    choice("Ask for password when locked", nil, $askPassword)
                }
                Text("Woodruff Remote · build \(ownBuild())").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(Color.black)
        .overlay(alignment: .top) { TopStrip() }
        .sheet(isPresented: $showing) {
            MacProSheet(reach: reach).environmentObject(hub).environmentObject(keyboard)
        }
    }

    /// One choice: its name, what it is in a few words where the name doesn't say, and its switch.
    private func choice(_ title: String, _ about: String?, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                if let about { Text(about).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .tint(Look.cyan)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }

    /// How far the pointer goes for a finger's stroke: slower at the left, faster at the right.
    private var tracking: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tracking speed").font(.body)
            HStack(spacing: 12) {
                Image(systemName: "tortoise.fill")
                Slider(value: $speed, in: 0...1).tint(Look.cyan).accessibilityLabel("Tracking speed")
                Image(systemName: "hare.fill")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// How the Mac Pro is reached just now; a tap opens its sheet.
    private var connection: some View {
        Button { showing = true } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Connection").font(.body).foregroundStyle(.white)
                    Text(Way.line(configured: hub.configured, settled: hub.settled, reached: hub.reached, online: hub.online, way: reach.way, delay: reach.delay))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Circle().fill(standing.level.colour).frame(width: 7, height: 7)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }

    private var standing: Standing {
        return Standing.of(configured: hub.configured, settled: hub.settled, reached: hub.reached, online: hub.online, locked: hub.state.locked == true)
    }
}
