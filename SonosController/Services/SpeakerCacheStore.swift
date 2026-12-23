import Foundation

struct SpeakerCacheStore: Sendable {
    private let speakersKey = "sonos.cached.speakers"
    private let selectedSpeakerIDKey = "sonos.cached.selectedSpeakerID"

    func loadSpeakers() -> [SonosSpeaker] {
        guard let data = UserDefaults.standard.data(forKey: speakersKey),
              let speakers = try? JSONDecoder().decode([SonosSpeaker].self, from: data) else {
            return []
        }
        return speakers
    }

    func saveSpeakers(_ speakers: [SonosSpeaker]) {
        guard let encoded = try? JSONEncoder().encode(speakers) else { return }
        UserDefaults.standard.set(encoded, forKey: speakersKey)
    }

    func loadSelectedSpeakerID() -> String? {
        UserDefaults.standard.string(forKey: selectedSpeakerIDKey)
    }

    func saveSelectedSpeakerID(_ id: String?) {
        if let id {
            UserDefaults.standard.set(id, forKey: selectedSpeakerIDKey)
        } else {
            UserDefaults.standard.removeObject(forKey: selectedSpeakerIDKey)
        }
    }
}
