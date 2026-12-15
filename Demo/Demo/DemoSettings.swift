import Foundation

enum DemoSettings {
    static var startURL: URL {
        let info = Bundle.main.infoDictionary ?? [:]
        let base = (info["DemoBaseURL"] as? String ?? "http://localhost:3000").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = info["DemoStartPath"] as? String ?? "/"
        return URL(string: base + path)!
    }
}
