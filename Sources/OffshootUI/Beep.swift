import AppKit

/// The sound for a command that can do nothing. The checks turn it off.
enum Beep {
    static var isOn = true
    static func play() { if isOn { NSSound.beep() } }
}
