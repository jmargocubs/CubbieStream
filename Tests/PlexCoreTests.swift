import Foundation

@main struct PlexCoreTests {
    static func main() async throws {
        let pin = try JSONDecoder().decode(PlexPIN.self, from: Data(#"{"id":42,"code":"abc","authToken":null}"#.utf8))
        precondition(pin.id == 42 && pin.code == "abc")
        let resources = try JSONDecoder().decode([PlexResource].self, from: Data(#"[{"name":"Shared","clientIdentifier":"machine-1","owned":false,"provides":"server","accessToken":"secret","connections":[{"uri":"https://fixture.plex.direct:32400","local":false,"relay":false}]}]"#.utf8))
        precondition(resources.count == 1 && !resources[0].owned && resources[0].connections[0].relay == false)
        let container = try JSONDecoder().decode(PlexContainer.self, from: Data(#"{"MediaContainer":{"totalSize":1,"Metadata":[{"ratingKey":"12","title":"Example","type":"movie"}]}}"#.utf8))
        precondition(container.MediaContainer.Metadata?.first?.ratingKey == "12")
        let versioned = try JSONDecoder().decode(PlexContainer.self, from: Data(#"{"MediaContainer":{"Metadata":[{"ratingKey":"24","title":"Episode","type":"episode","Media":[{"id":7,"container":"mkv","videoCodec":"hevc","audioCodec":"aac","bitrate":7000,"Part":[{"id":9,"key":"/library/parts/9/file.mkv","Stream":[{"id":1,"streamType":1,"codec":"hevc"}]}]}]}]}}"#.utf8))
        precondition(versioned.MediaContainer.Metadata?.first?.Media?.first?.Part?.first?.Stream?.first?.codec == "hevc")
        print("Plex DTO fixtures passed")
    }
}
