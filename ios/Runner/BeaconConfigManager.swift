import Foundation

struct BeaconConfigEntry {
    let name: String
    let lat: Double
    let lon: Double
}

final class BeaconConfigManager {

    private let baseURLString = "https://raw.githubusercontent.com/anastasiavfedulova-cyber/cities/main/"
    private let cacheFileName = "beacon_cache.json"

    private var cityName: String = "Неизвестный город"
    private var configVersion: Int = 0
    private var beaconMap: [Int: BeaconConfigEntry] = [:]

    func load(cityId: String, completion: (() -> Void)? = nil) {
        guard let url = URL(string: "\(baseURLString)\(cityId).json") else {
            loadFromCache()
            completion?()
            return
        }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10.0)
        let task = URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self = self else { return }
            let parsedFromNetwork = data.flatMap { error == nil ? self.parse(data: $0) : nil } ?? false
            if parsedFromNetwork, let data = data {
                self.writeCache(data: data)
            } else {
                self.loadFromCache()
            }
            completion?()
        }
        task.resume()
    }

    private func cacheURL() -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent(cacheFileName)
    }

    private func writeCache(data: Data) {
        try? data.write(to: cacheURL())
    }

    private func loadFromCache() {
        guard let data = try? Data(contentsOf: cacheURL()) else { return }
        _ = parse(data: data)
    }

    @discardableResult
    private func parse(data: Data) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }

        let city = json["city"] as? String ?? "Неизвестный город"
        let version = json["version"] as? Int ?? 0
        let beaconsArray = json["beacons"] as? [[String: Any]] ?? []

        var map: [Int: BeaconConfigEntry] = [:]
        for entry in beaconsArray {
            guard let minor = entry["minor"] as? Int, let name = entry["name"] as? String else {
                continue
            }
            let lat = entry["lat"] as? Double ?? 0.0
            let lon = entry["lon"] as? Double ?? 0.0
            map[minor] = BeaconConfigEntry(name: name, lat: lat, lon: lon)
        }

        cityName = city
        configVersion = version
        beaconMap = map
        return true
    }

    func name(forMinor minor: Int) -> String? {
        return beaconMap[minor]?.name
    }

    func entry(forMinor minor: Int) -> BeaconConfigEntry? {
        return beaconMap[minor]
    }

    func getCityName() -> String {
        return cityName
    }

    func getVersion() -> Int {
        return configVersion
    }
}