struct ScreenTarget: Hashable { var speaker: SpeakerID; var display: String?; init(speaker: SpeakerID, display: String? = nil) { (self.speaker, self.display) = (speaker, display) } }
