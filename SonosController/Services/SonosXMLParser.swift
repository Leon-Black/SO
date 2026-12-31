import Foundation

struct SonosXMLParser: Sendable {
    struct DeviceDescription: Sendable {
        let roomName: String
        let udn: String
    }

    struct DIDLTrack: Sendable {
        let title: String
        let artist: String
        let album: String
        let artworkPath: String?
        let resourceURI: String
        let durationSeconds: Double
    }

    struct DIDLFavorite: Sendable {
        let id: String
        let title: String
        let description: String
        let artworkPath: String?
        let resourceURI: String
        let resourceMetadata: String
        let favoriteType: String
    }

    static func escapeXML(_ value: String) -> String {
        value
            .replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;")
            .replacing("'", with: "&apos;")
    }

    func extractTagValue(_ tagName: String, from xml: String) -> String? {
        let parser = SingleTagCollector(targetTag: tagName)
        return parser.parse(xml: xml)
    }

    func extractTagValues(_ tagNames: Set<String>, from xml: String) -> [String: String] {
        guard !tagNames.isEmpty else { return [:] }
        let parser = MultiTagCollector(targetTags: tagNames)
        return parser.parse(xml: xml)
    }

    func parseDeviceDescription(xml: String) -> DeviceDescription? {
        let roomName = extractTagValue("roomName", from: xml)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let udn = extractTagValue("UDN", from: xml)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let roomName, !roomName.isEmpty else { return nil }
        return DeviceDescription(roomName: roomName, udn: udn ?? roomName)
    }

    func parseDIDLTracks(xml: String) -> [DIDLTrack] {
        let collector = DIDLTrackCollector()
        return collector.parse(xml: xml)
    }

    func parseDIDLFavorites(xml: String) -> [DIDLFavorite] {
        let collector = DIDLFavoriteCollector()
        return collector.parse(xml: xml)
    }

    func parseAvailableMusicServices(xml: String) -> [MusicServiceDescriptor] {
        let collector = MusicServiceDescriptorCollector()
        return collector.parse(xml: xml)
    }

    /// 提取可由音箱本地内容目录直接浏览的对象编号（例如 Sonos 自建歌单 `SQ:12` 或本地音乐库容器）。
    func extractLocalBrowseObjectID(resourceURI: String, resourceMetadata: String) -> String? {
        if let savedQueueID = extractSavedQueueObjectID(from: resourceURI) {
            return savedQueueID
        }

        guard !resourceMetadata.isEmpty else { return nil }
        let collector = LocalBrowseObjectIDCollector()
        return collector.parse(xml: resourceMetadata)
    }

    private func extractSavedQueueObjectID(from resourceURI: String) -> String? {
        let marker = "savedqueues.rsq#"
        guard let range = resourceURI.range(of: marker, options: .caseInsensitive) else {
            return nil
        }
        let suffix = resourceURI[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suffix.isEmpty else { return nil }
        return "SQ:\(suffix)"
    }

    func parseDurationSeconds(_ timeString: String?) -> Double {
        guard let timeString, !timeString.isEmpty else { return 0 }
        let parts = timeString.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return 0 }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    func resolveArtworkURL(path: String?, speakerHost: String, speakerPort: Int) -> URL? {
        guard let rawPath = path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return nil
        }
        if rawPath.hasPrefix("http://") || rawPath.hasPrefix("https://") {
            return URL(string: rawPath)
        }
        let normalizedPath = rawPath.hasPrefix("/") ? rawPath : "/\(rawPath)"
        return URL(string: "http://\(speakerHost):\(speakerPort)\(normalizedPath)")
    }

    func parseSearchCategoriesFromPresentationMap(
        xml: String,
        stringsXML: String? = nil
    ) -> [MusicServiceSearchCategory] {
        let localizedStrings = stringsXML.map { StringsTableCollector().parse(xml: $0) } ?? [:]
        return PresentationMapSearchCollector(localizedStrings: localizedStrings).parse(xml: xml)
    }
}

private final class SingleTagCollector: NSObject, XMLParserDelegate {
    private let targetTag: String
    private var isCollecting = false
    private var buffer = ""
    private var result: String?

    init(targetTag: String) {
        self.targetTag = targetTag
    }

    func parse(xml: String) -> String? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return result
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if result != nil { return }
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if elementName == targetTag || localName == targetTag {
            isCollecting = true
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isCollecting {
            buffer += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if isCollecting, let text = String(data: CDATABlock, encoding: .utf8) {
            buffer += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard isCollecting else { return }
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if elementName == targetTag || localName == targetTag {
            isCollecting = false
            result = buffer
            parser.abortParsing()
        }
    }
}

private final class MultiTagCollector: NSObject, XMLParserDelegate {
    private let targetTags: Set<String>
    private var activeTag: String?
    private var buffer = ""
    private var results: [String: String] = [:]

    init(targetTags: Set<String>) {
        self.targetTags = targetTags
    }

    func parse(xml: String) -> [String: String] {
        guard let data = xml.data(using: .utf8) else { return [:] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return results
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let matchedTag: String? = targetTags.contains(elementName)
            ? elementName
            : (targetTags.contains(localName) ? localName : nil)
        if let matchedTag, results[matchedTag] == nil {
            activeTag = matchedTag
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeTag != nil {
            buffer += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if activeTag != nil, let text = String(data: CDATABlock, encoding: .utf8) {
            buffer += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let currentTag = activeTag else { return }
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if elementName == currentTag || localName == currentTag {
            results[currentTag] = buffer
            activeTag = nil
            buffer = ""
            if results.count == targetTags.count {
                parser.abortParsing()
            }
        }
    }
}

private final class DIDLTrackCollector: NSObject, XMLParserDelegate {
    private var tracks: [SonosXMLParser.DIDLTrack] = []
    private var insideItem = false
    private var currentElement = ""
    private var elementBuffer = ""
    private var title = ""
    private var artist = ""
    private var album = ""
    private var artworkPath = ""
    private var resourceURI = ""
    private var durationRaw = ""

    func parse(xml: String) -> [SonosXMLParser.DIDLTrack] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return tracks
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "item" {
            insideItem = true
            title = ""
            artist = ""
            album = ""
            artworkPath = ""
            resourceURI = ""
            durationRaw = ""
        }
        if insideItem {
            currentElement = localName
            elementBuffer = ""
            if localName == "res", durationRaw.isEmpty, let duration = attributeDict["duration"], !duration.isEmpty {
                durationRaw = duration
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        elementBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        elementBuffer += text
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if insideItem, localName == currentElement {
            let trimmed = elementBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                switch localName {
                case "title" where title.isEmpty:
                    title = trimmed
                case "creator" where artist.isEmpty:
                    artist = trimmed
                case "album" where album.isEmpty:
                    album = trimmed
                case "albumArtURI" where artworkPath.isEmpty:
                    artworkPath = trimmed
                case "res" where resourceURI.isEmpty:
                    resourceURI = trimmed
                default:
                    break
                }
            }
            elementBuffer = ""
            currentElement = ""
        }
        if localName == "item" && insideItem {
            insideItem = false
            let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedArt = artworkPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedURI = resourceURI.trimmingCharacters(in: .whitespacesAndNewlines)

            tracks.append(
                SonosXMLParser.DIDLTrack(
                    title: cleanedTitle.isEmpty ? String(localized: "未知曲目") : cleanedTitle,
                    artist: cleanedArtist,
                    album: cleanedAlbum,
                    artworkPath: cleanedArt.isEmpty ? nil : cleanedArt,
                    resourceURI: cleanedURI,
                    durationSeconds: parseDuration(durationRaw)
                )
            )
        }
    }

    private func parseDuration(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let parts = trimmed.split(separator: ":").compactMap { Double($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        }
        if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return 0
    }
}

private final class DIDLFavoriteCollector: NSObject, XMLParserDelegate {
    private var favorites: [SonosXMLParser.DIDLFavorite] = []
    private var insideItem = false
    private var currentElement = ""
    private var elementBuffer = ""
    private var itemID = ""
    private var title = ""
    private var itemDescription = ""
    private var artworkPath = ""
    private var resourceURI = ""
    private var resourceMetadata = ""
    private var favoriteType = ""

    func parse(xml: String) -> [SonosXMLParser.DIDLFavorite] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return favorites
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "item" {
            insideItem = true
            itemID = attributeDict["id"] ?? ""
            title = ""
            itemDescription = ""
            artworkPath = ""
            resourceURI = ""
            resourceMetadata = ""
            favoriteType = ""
        }
        if insideItem {
            currentElement = localName
            elementBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideItem else { return }
        elementBuffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard insideItem, let text = String(data: CDATABlock, encoding: .utf8) else { return }
        elementBuffer += text
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if insideItem, localName == currentElement {
            let trimmed = elementBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                switch localName {
                case "title" where title.isEmpty:
                    title = trimmed
                case "description" where itemDescription.isEmpty:
                    itemDescription = trimmed
                case "albumArtURI" where artworkPath.isEmpty:
                    artworkPath = trimmed
                case "res" where resourceURI.isEmpty:
                    resourceURI = trimmed
                case "resMD" where resourceMetadata.isEmpty:
                    resourceMetadata = trimmed
                case "type" where favoriteType.isEmpty:
                    favoriteType = trimmed
                default:
                    break
                }
            }
            elementBuffer = ""
            currentElement = ""
        }
        if localName == "item" && insideItem {
            insideItem = false
            let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedDescription = itemDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedArt = artworkPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedURI = resourceURI.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedMetadata = resourceMetadata.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedType = favoriteType.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedID = itemID.isEmpty ? "favorite-\(favorites.count + 1)-\(cleanedTitle)" : itemID

            favorites.append(
                SonosXMLParser.DIDLFavorite(
                    id: resolvedID,
                    title: cleanedTitle.isEmpty ? String(localized: "未命名收藏") : cleanedTitle,
                    description: cleanedDescription,
                    artworkPath: cleanedArt.isEmpty ? nil : cleanedArt,
                    resourceURI: cleanedURI,
                    resourceMetadata: cleanedMetadata,
                    favoriteType: cleanedType
                )
            )
        }
    }
}

private final class MusicServiceDescriptorCollector: NSObject, XMLParserDelegate {
    private var services: [MusicServiceDescriptor] = []
    private var currentID = ""
    private var currentName = ""
    private var currentSecureURI = ""
    private var currentAuthType = ""
    private var currentPresentationMapURI: String?
    private var currentStringsURI: String?
    private var currentManifestURI: String?
    private var insideService = false

    func parse(xml: String) -> [MusicServiceDescriptor] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return services
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "Service" {
            insideService = true
            currentID = attributeDict["Id"] ?? ""
            currentName = attributeDict["Name"] ?? ""
            currentSecureURI = attributeDict["SecureUri"] ?? attributeDict["Uri"] ?? ""
            currentAuthType = ""
            currentPresentationMapURI = nil
            currentStringsURI = nil
            currentManifestURI = nil
        } else if localName == "Policy" && insideService {
            currentAuthType = attributeDict["Auth"] ?? attributeDict["auth"] ?? ""
        } else if localName.caseInsensitiveCompare("PresentationMap") == .orderedSame && insideService {
            if let uri = Self.extractURI(from: attributeDict), !uri.isEmpty {
                currentPresentationMapURI = uri
            }
        } else if localName.caseInsensitiveCompare("Strings") == .orderedSame && insideService {
            if let uri = Self.extractURI(from: attributeDict), !uri.isEmpty {
                currentStringsURI = uri
            }
        } else if localName.caseInsensitiveCompare("Manifest") == .orderedSame && insideService {
            if let uri = Self.extractURI(from: attributeDict), !uri.isEmpty {
                currentManifestURI = uri
            }
        }
    }

    private static func extractURI(from attributes: [String: String]) -> String? {
        attributes["Uri"] ?? attributes["uri"] ?? attributes["URI"]
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "Service" && insideService {
            insideService = false
            if !currentID.isEmpty && !currentSecureURI.isEmpty {
                services.append(
                    MusicServiceDescriptor(
                        id: currentID,
                        name: currentName,
                        secureURI: currentSecureURI,
                        authType: currentAuthType,
                        presentationMapURI: currentPresentationMapURI,
                        stringsURI: currentStringsURI,
                        manifestURI: currentManifestURI
                    )
                )
            }
        }
    }
}

private final class StringsTableCollector: NSObject, XMLParserDelegate {
    private var preferredTable: [String: String] = [:]
    private var fallbackTable: [String: String] = [:]
    private var currentLanguage = ""
    private var currentStringID = ""
    private var currentValue = ""
    private var insideString = false

    func parse(xml: String) -> [String: String] {
        guard let data = xml.data(using: .utf8) else { return [:] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return fallbackTable.merging(preferredTable) { _, preferred in preferred }
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "stringtable" {
            currentLanguage = (attributeDict["xml:lang"] ?? attributeDict["lang"] ?? "").lowercased()
        } else if localName == "string" {
            currentStringID = attributeDict["stringId"] ?? ""
            currentValue = ""
            insideString = !currentStringID.isEmpty
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if insideString {
            currentValue += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if insideString, let text = String(data: CDATABlock, encoding: .utf8) {
            currentValue += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "string" && insideString {
            insideString = false
            let cleaned = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            if currentLanguage.hasPrefix("zh") {
                preferredTable[currentStringID] = cleaned
            } else if currentLanguage.hasPrefix("en") || fallbackTable[currentStringID] == nil {
                fallbackTable[currentStringID] = cleaned
            }
        }
    }
}

private final class PresentationMapSearchCollector: NSObject, XMLParserDelegate {
    private let localizedStrings: [String: String]
    private var categories: [MusicServiceSearchCategory] = []
    private var seenMappedIDs: Set<String> = []
    private var insideSearchCategories = false

    init(localizedStrings: [String: String]) {
        self.localizedStrings = localizedStrings
    }

    func parse(xml: String) -> [MusicServiceSearchCategory] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return categories
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "SearchCategories" {
            insideSearchCategories = true
            return
        }
        guard insideSearchCategories else { return }

        if localName == "Category" {
            let standardID = attributeDict["id"] ?? ""
            let mappedID = (attributeDict["mappedId"]?.isEmpty == false ? attributeDict["mappedId"]! : standardID)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mappedID.isEmpty, seenMappedIDs.insert(mappedID).inserted else { return }
            let title = Self.displayTitle(forStandardID: standardID, fallback: mappedID)
            categories.append(MusicServiceSearchCategory(id: mappedID, title: title))
        } else if localName == "CustomCategory" {
            let stringID = attributeDict["stringId"] ?? ""
            let mappedID = (attributeDict["mappedId"] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !mappedID.isEmpty, seenMappedIDs.insert(mappedID).inserted else { return }
            let title = localizedStrings[stringID]
                ?? Self.displayTitle(forStandardID: stringID, fallback: stringID.isEmpty ? mappedID : stringID)
            categories.append(MusicServiceSearchCategory(id: mappedID, title: title))
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "SearchCategories" {
            insideSearchCategories = false
        }
    }

    private static func displayTitle(forStandardID rawID: String, fallback: String) -> String {
        switch rawID.lowercased() {
        case "tracks", "track", "songs", "song":
            String(localized: "歌曲")
        case "albums", "album":
            String(localized: "专辑")
        case "artists", "artist":
            String(localized: "艺人")
        case "playlists", "playlist":
            String(localized: "歌单")
        case "stations", "station", "radios", "radio":
            String(localized: "电台")
        case "podcasts", "podcast", "shows", "show":
            String(localized: "播客")
        case "genres", "genre":
            String(localized: "流派")
        case "composers", "composer":
            String(localized: "作曲家")
        case "people", "users", "user":
            String(localized: "用户")
        default:
            fallback
        }
    }
}

private final class LocalBrowseObjectIDCollector: NSObject, XMLParserDelegate {
    private var foundRootNode = false
    private var isContainerElement = false
    private var candidateID = ""
    private var currentElement = ""
    private var upnpClass = ""

    func parse(xml: String) -> String? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()

        let cleanedID = candidateID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return nil }

        if cleanedID.hasPrefix("SQ:"), cleanedID.count > 3 {
            return cleanedID
        }

        let isLocalLibraryPrefix = cleanedID.hasPrefix("A:") || cleanedID.hasPrefix("S:")
        let cleanedClass = upnpClass.trimmingCharacters(in: .whitespacesAndNewlines)
        let isContainerClass = cleanedClass.contains("object.container")

        if isLocalLibraryPrefix && (isContainerElement || isContainerClass) {
            return cleanedID
        }

        return nil
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if !foundRootNode && (localName == "container" || localName == "item") {
            foundRootNode = true
            isContainerElement = (localName == "container")
            candidateID = attributeDict["id"] ?? ""
        } else if foundRootNode {
            currentElement = localName
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if foundRootNode && currentElement == "class" {
            upnpClass += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if foundRootNode && currentElement == "class",
           let text = String(data: CDATABlock, encoding: .utf8) {
            upnpClass += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == currentElement {
            currentElement = ""
        }
        if foundRootNode && (localName == "container" || localName == "item") {
            parser.abortParsing()
        }
    }
}
