import UIKit
import Metal

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UINavigationController(
            rootViewController: ProbeController(style: .insetGrouped)
        )
        self.window = window
        window.makeKeyAndVisible()
    }
}

final class ProbeController: UITableViewController {
    private var rows = [String]()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "GameData · v1"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 60
        if let gpu = MTLCreateSystemDefaultDevice(), gpu.makeCommandQueue() != nil {
            rows.append("Metal · \(gpu.name)")
        } else {
            rows.append("Error · Metal command queue unavailable")
        }
        for name in ["manifest.schema", "scene.schema", "mesh.layout"] {
            rows.append(check(name))
        }
    }

    private func check(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            return "Missing · \(name).json"
        }
        do {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            guard let doc = json as? [String: Any] else { return "Invalid · \(name)" }
            if name == "mesh.layout" {
                guard doc["magic"] as? String == "GDM1", doc["version"] as? Int == 1,
                      (doc["header"] as? [String: Any])?["bytes"] as? Int == 64,
                      (doc["vertex"] as? [String: Any])?["bytes"] as? Int == 32,
                      (doc["range"] as? [String: Any])?["bytes"] as? Int == 12
                else { return "Layout mismatch · \(name)" }
                return "GDM1 · 64 B header, 32 B vertex, 12 B range"
            }
            guard let fields = doc["properties"] as? [String: Any],
                  let version = fields["version"] as? [String: Any],
                  version["const"] as? Int == 1,
                  let required = doc["required"] as? [String],
                  Set(required) == Set(fields.keys) else { return "Schema mismatch · \(name)" }
            return "\(name) · \(required.count) required fields"
        } catch {
            return "Error · \(name) · \(error.localizedDescription)"
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    override func tableView(_ tableView: UITableView,
                            cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = rows[indexPath.row]
        content.textProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        return cell
    }
}
