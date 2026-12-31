import UIKit
import MetalKit
import UniformTypeIdentifiers

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let screen = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: screen)
        let nav = UINavigationController(rootViewController: Library(style: .insetGrouped))
        nav.navigationBar.prefersLargeTitles = true
        nav.view.tintColor = .systemTeal
        window.rootViewController = nav
        self.window = window
        window.makeKeyAndVisible()
    }
    func sceneWillResignActive(_ scene: UIScene) {
        let nav = window?.rootViewController as? UINavigationController
        (nav?.topViewController as? Canvas)?.stop()
    }
    func sceneDidBecomeActive(_ scene: UIScene) {
        let nav = window?.rootViewController as? UINavigationController
        (nav?.topViewController as? Canvas)?.resume()
    }
}

private func importFolder(_ url: URL, to destination: URL) throws -> Package {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    var answer: Result<Package,Error>?
    var issue: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &issue) { root in
        answer = Result { try Package.install(root, at: destination) }
    }
    if let issue = issue { throw issue }
    guard let result = answer else { throw Fault("Không đọc được thư mục") }
    return try result.get()
}

final class Library: UITableViewController, UIDocumentPickerDelegate {
    private var package: Package?
    private var status = "Chọn thư mục GameData chứa manifest.json. Nếu nhận tệp ZIP, hãy giải nén trong Tệp trước."
    private var busy = false
    private let destination = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("GameData", isDirectory: true)
    private let worker = DispatchQueue(label: "viewer.reader",qos: .userInitiated)

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Thư viện cảnh"
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 86
        if FileManager.default.fileExists(atPath: destination.path) { load(nil) }
    }
    private func setBusy(_ value: Bool, _ text: String) {
        busy = value
        status = text
        tableView.allowsSelection = !value
        tableView.reloadData()
        UIAccessibility.post(notification: .announcement,argument: text)
    }
    private func load(_ url: URL?) {
        let target = destination
        setBusy(true,"Đang kiểm tra tệp và mã SHA-256…")
        worker.async {
            let result = Result { () throws -> Package in
                if let url = url { return try importFolder(url,to: target) }
                return try Package.read(target)
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    self.package = data
                    self.setBusy(false,"Đã xác minh \(data.manifest.files.count) tệp. Dữ liệu nằm trong Documents/GameData.")
                case .failure(let error):
                    self.setBusy(false,"Không thể mở gói. " + error.localizedDescription)
                }
            }
        }
    }
    override func numberOfSections(in tableView: UITableView) -> Int { package == nil ? 1 : 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : (package?.manifest.heists.count ?? 0)
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "GameData v1" : "Chọn cảnh"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? status : "Kéo bên trái để di chuyển, bên phải để nhìn. Camera tự do có thể đi xuyên bề mặt."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle,reuseIdentifier: nil)
        var c = cell.defaultContentConfiguration()
        c.textProperties.numberOfLines = 0
        c.secondaryTextProperties.numberOfLines = 0
        if indexPath.section == 0 {
            c.image = UIImage(systemName: "folder.badge.plus")
            c.text = package == nil ? "Nhập thư mục" : "Nhập gói khác"
            c.secondaryText = "Chọn trong ứng dụng Tệp"
            if busy {
                let indicator = UIActivityIndicatorView(style: .medium)
                indicator.startAnimating()
                cell.accessoryView = indicator
            }
        } else if let item = package?.manifest.heists[indexPath.row] {
            c.image = UIImage(systemName: "viewfinder")
            c.text = item.name
            c.secondaryText = "\(item.dependencies.count) tệp tài nguyên"
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = c
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath,animated: true)
        guard !busy else { return }
        if indexPath.section == 0 {
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.delegate = self
            present(picker,animated: true)
        } else if let data = package {
            let item = data.manifest.heists[indexPath.row]
            setBusy(true,"Đang nạp \(item.name)…")
            worker.async {
                let result = Result { try Renderer(data,item) }
                DispatchQueue.main.async {
                    switch result {
                    case .success(let renderer):
                        self.setBusy(false,"Đã xác minh \(data.manifest.files.count) tệp.")
                        let controller = Canvas()
                        controller.renderer = renderer
                        controller.title = item.name
                        self.navigationController?.pushViewController(controller,animated: true)
                    case .failure(let error):
                        self.setBusy(false,error.localizedDescription)
                    }
                }
            }
        }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let file = urls.first else { return }
        if package == nil { load(file); return }
        let confirm = UIAlertController(title: "Thay gói hiện tại?",message: "Ứng dụng sẽ kiểm tra gói mới trước khi thay dữ liệu đã lưu.",preferredStyle: .alert)
        confirm.addAction(UIAlertAction(title: "Hủy",style: .cancel))
        confirm.addAction(UIAlertAction(title: "Nhập",style: .default) { _ in self.load(file) })
        present(confirm,animated: true)
    }
}

final class Canvas: UIViewController {
    var renderer: Renderer!
    private var metal: MTKView!
    private let ring = UIView(), knob = UIView()
    private var moveTouch: UITouch?, lookTouch: UITouch?
    private var origin = CGPoint.zero
    private var failed = false
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        metal = MTKView(frame: .zero,device: renderer.device)
        metal.depthStencilPixelFormat = .depth32Float
        metal.colorPixelFormat = .bgra8Unorm_srgb
        metal.clearColor = MTLClearColorMake(0.025,0.038,0.055,1)
        metal.preferredFramesPerSecond = 60
        metal.isMultipleTouchEnabled = true
        metal.delegate = renderer
        view = metal
        ring.bounds.size = CGSize(width: 100,height: 100)
        ring.layer.cornerRadius = 50
        ring.layer.borderColor = UIColor.white.withAlphaComponent(0.75).cgColor
        ring.layer.borderWidth = 2
        ring.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        ring.isUserInteractionEnabled = false
        ring.isHidden = true
        knob.bounds.size = CGSize(width: 36,height: 36)
        knob.layer.cornerRadius = 18
        knob.backgroundColor = .white
        ring.addSubview(knob)
        metal.addSubview(ring)
        renderer.onError = { [weak self] text in
            guard let self = self, !self.failed, self.view.window != nil else { return }
            self.failed = true
            self.stop()
            let alert = UIAlertController(title: "Lỗi Metal",message: text,preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Về thư viện",style: .default) { [weak self] _ in
                self?.navigationController?.popViewController(animated: true)
            })
            self.present(alert,animated: true)
        }
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); resume() }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); stop() }
    func stop() {
        metal?.isPaused = true
        moveTouch = nil
        lookTouch = nil
        renderer.movement = .zero
        ring.isHidden = true
    }
    func resume() { if !failed { metal?.isPaused = false } }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: view)
            if p.x < view.bounds.midX {
                if moveTouch == nil {
                    moveTouch = t
                    origin = p
                    ring.center = p
                    knob.center = CGPoint(x: 50,y: 50)
                    ring.isHidden = false
                }
            } else if lookTouch == nil { lookTouch = t }
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: view)
            if t === moveTouch {
                let x = p.x-origin.x, y = p.y-origin.y
                let d = max(42,hypot(x,y))
                renderer.movement = SIMD2<Float>(Float(x/d),Float(-y/d))
                knob.center = CGPoint(x: 50 + x/d*42,y: 50 + y/d*42)
            } else if t === lookTouch {
                let before = t.previousLocation(in: view)
                renderer.look(CGPoint(x: p.x-before.x,y: p.y-before.y))
            }
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            if t === moveTouch { moveTouch = nil; renderer.movement = .zero; ring.isHidden = true }
            if t === lookTouch { lookTouch = nil }
        }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches,with: event) }
}
