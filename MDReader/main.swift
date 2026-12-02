import Cocoa
import WebKit

// MARK: - 中文右键菜单

/// WKWebView 默认右键菜单是英文的（因为 App 未声明中文本地化）。
/// 这里重写 willOpenMenu，把菜单项标题逐个替换成中文，功能（target/action）保持不变。
final class LocalizedWebView: WKWebView {

    private static let zhMap: [String: String] = [
        "Copy": "拷贝",
        "Cut": "剪切",
        "Paste": "粘贴",
        "Delete": "删除",
        "Select All": "全选",
        "Copy Link": "拷贝链接",
        "Copy Link Address": "拷贝链接地址",
        "Copy Image": "拷贝图像",
        "Copy Image Address": "拷贝图像地址",
        "Copy Image URL": "拷贝图像地址",
        "Save Image": "存储图像",
        "Save Image As…": "存储图像为…",
        "Save Image As...": "存储图像为…",
        "Add Image to Photos": "添加到「照片」",
        "Open Link": "打开链接",
        "Open Link in New Window": "在新窗口打开链接",
        "Open Link in New Tab": "在新标签页打开链接",
        "Open Image": "打开图像",
        "Open Image in New Window": "在新窗口打开图像",
        "Open Media in New Window": "在新窗口打开媒体",
        "Download Linked File": "下载链接文件",
        "Download Image": "下载图像",
        "Reload": "重新加载",
        "Back": "后退",
        "Forward": "前进",
        "Services": "服务",
        "Font": "字体",
        "Speech": "语音",
        "Start Speaking": "开始朗读",
        "Stop Speaking": "停止朗读",
        "Translate": "翻译",
        "Translate Selection": "翻译所选内容",
        "Search with Google": "用 Google 搜索",
        "Search Web": "在网页中搜索",
        "Inspect Element": "检查元素",
        "Show Writing Tools": "显示书写工具",
        "Writing Tools": "书写工具",
        "Proofread": "校对",
        "Rewrite": "重写",
        "Friendly": "友好",
        "Professional": "专业",
        "Concise": "简洁",
        "Summary": "摘要",
        "Key Points": "要点",
        "List": "列表",
        "Table": "表格",
        "Compose": "撰写",
        "Copy Selection": "拷贝所选内容",
        "Look Up": "查询"
    ]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        LocalizedWebView.localize(menu)
    }

    private static func localize(_ menu: NSMenu) {
        for item in menu.items {
            if let sub = item.submenu { localize(sub) }
            let title = item.title
            if title.isEmpty { continue }
            if let hit = zhMap[title] { item.title = hit; continue }
            // 动态标题：Look Up “xx” / Search with xx
            if let r = title.range(of: "Look Up") {
                item.title = "查询" + title[r.upperBound...]
            } else if let r = title.range(of: "Search with ") {
                item.title = "用 " + title[r.upperBound...] + " 搜索"
            }
        }
    }
}

// MARK: - 单个阅读窗口（每个 .md 文件独占一个实例）

final class ReaderWindowController: NSWindowController, WKNavigationDelegate, WKScriptMessageHandler {

    var webView: LocalizedWebView!
    var pendingPath: String?
    var pageLoaded = false
    var didLoadFile = false
    /// 启动时的空白窗口：页面加载后若仍无文件，弹一次打开面板
    var isVirgin = false
    var currentPath: String?

    init(path: String?, autoPrompt: Bool = false) {
        let frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "MD Reader"
        window.minSize = NSSize(width: 620, height: 420)
        super.init(window: window)

        self.pendingPath = path
        self.isVirgin = autoPrompt

        let contentController = WKUserContentController()
        contentController.add(self, name: "native")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController

        webView = LocalizedWebView(frame: frame, configuration: config)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.width, .height]
        window.contentView = webView

        if let url = Bundle.main.url(forResource: "reader", withExtension: "html") {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 系统投递文件时调用：页面已就绪就直接载入，否则排队
    func loadOrQueue(_ path: String) {
        isVirgin = false
        if pageLoaded { loadPath(path) } else { pendingPath = path }
    }

    func eval(_ js: String) { webView.evaluateJavaScript(js, completionHandler: nil) }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
        if let path = pendingPath {
            pendingPath = nil
            loadPath(path)
        } else if isVirgin {
            // 系统投递 openFile 的时机可能略晚于页面加载完成，留一段宽限期。
            // 用非模态面板，避免阻塞后续 openFile 事件。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self, self.isVirgin, !self.didLoadFile else { return }
                self.promptOpenIntoSelf()
            }
        }
    }

    // MARK: 载入文档

    func loadPath(_ path: String) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return }
        didLoadFile = true
        isVirgin = false
        currentPath = path
        let text = decode(data)
        let name = (path as NSString).lastPathComponent
        let payload: [String] = [text, name, path]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: jsonData, encoding: .utf8) else { return }

        eval("window.__mdLoad(" + json + ")")
        window?.title = name
        NSDocumentController.shared.noteNewRecentDocumentURL(URL(fileURLWithPath: path))
    }

    /// 先按 UTF-8 解，失败再按 GB18030，最后兜底 Latin-1
    func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gbk = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if gbk != kCFStringEncodingInvalidId,
           let s = String(data: data, encoding: String.Encoding(rawValue: gbk)) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func makeOpenPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedFileTypes = ["md", "markdown", "mdown", "mkd", "txt"]
        panel.message = "选择一个或多个 Markdown 文件"
        panel.prompt = "打开"
        return panel
    }

    func promptOpenIntoSelf() {
        let panel = Self.makeOpenPanel()
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.loadPath(url.path) }
        }
    }

    // MARK: JS -> 原生

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        DispatchQueue.main.async {
            switch type {
            case "open":
                AppDelegate.shared?.openNewWindowsWithPanel()
            case "reveal":
                if let path = dict["path"] as? String {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            default:
                break
            }
        }
    }
}

// MARK: - 应用主体

final class AppDelegate: NSObject, NSApplicationDelegate {

    static weak var shared: AppDelegate?

    private var windowControllers: [ReaderWindowController] = []
    private var launched = false
    private var startupPaths: [String] = []
    private var windowSeq = 0
    /// 启动宽限期内是否收到过系统投递的文件；收到就不再弹空白窗口的打开面板
    private var gotStartupFile = false

    // MARK: 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApplication.shared.setActivationPolicy(.regular)
        buildMainMenu()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowWillClose(_:)),
            name: NSWindow.willCloseNotification,
            object: nil)

        launched = true
        if !startupPaths.isEmpty {
            gotStartupFile = true
            let paths = startupPaths
            startupPaths.removeAll()
            for p in paths { _ = makeWindow(path: p) }
        } else {
            // 系统可能在 didFinishLaunching 之后才投递 openFile，这里延迟建空白窗口，
            // 若期间收到文件就用那个窗口，不再多开一个空窗。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self, !self.gotStartupFile else { return }
                if self.windowControllers.isEmpty {
                    _ = self.makeWindow(path: nil, autoPrompt: true)
                }
            }
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 从 Finder 双击 / 默认打开方式进入时，系统会调用这里
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        if !launched {
            startupPaths.append(filename)
            return true
        }
        gotStartupFile = true
        // 每个文件无条件新开一个窗口，互不覆盖
        _ = makeWindow(path: filename)
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if !launched {
            startupPaths.append(contentsOf: filenames)
            return
        }
        gotStartupFile = true
        for f in filenames { _ = makeWindow(path: f) }
    }

    @discardableResult
    private func makeWindow(path: String?, autoPrompt: Bool = false) -> ReaderWindowController {
        let wc = ReaderWindowController(path: path, autoPrompt: autoPrompt)
        let i = windowSeq % 6
        windowSeq += 1
        windowControllers.append(wc)
        wc.showWindow(nil)
        // 显示之后再错位，避免被窗口位置恢复机制覆盖
        if let w = wc.window {
            DispatchQueue.main.async {
                var f = w.frame
                f.origin.x += CGFloat(i * 40)
                f.origin.y -= CGFloat(i * 40)
                w.setFrame(f, display: true)
                w.orderFront(nil)
            }
        }
        return wc
    }

    @objc private func windowWillClose(_ note: Notification) {
        guard let w = note.object as? NSWindow else { return }
        if let wc = windowControllers.first(where: { $0.window === w }) {
            // 断开 WKUserContentController 对 Handler 的强引用，避免循环持有
            wc.webView.configuration.userContentController.removeScriptMessageHandler(forName: "native")
        }
        windowControllers.removeAll { $0.window === w }
    }

    private func focusedWC() -> ReaderWindowController? {
        if let wc = NSApplication.shared.keyWindow?.windowController as? ReaderWindowController {
            return wc
        }
        return windowControllers.first
    }

    func openNewWindowsWithPanel() {
        let panel = ReaderWindowController.makeOpenPanel()
        panel.begin { [weak self] result in
            guard result == .OK, let self = self else { return }
            for url in panel.urls { _ = self.makeWindow(path: url.path) }
        }
    }

    // MARK: 菜单栏

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 MD Reader",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 MD Reader",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 MD Reader",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 文件
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "文件")
        fileItem.submenu = fileMenu
        let newItem = NSMenuItem(title: "新建窗口", action: #selector(newWindow(_:)), keyEquivalent: "n")
        newItem.target = self
        fileMenu.addItem(newItem)
        let openItem = NSMenuItem(title: "打开…", action: #selector(openDocument(_:)), keyEquivalent: "o")
        openItem.target = self
        fileMenu.addItem(openItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口",
                         action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // 编辑
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "拷贝", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "全选", action: Selector(("selectAll:")), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let findItem = NSMenuItem(title: "查找…", action: #selector(focusSearch(_:)), keyEquivalent: "f")
        findItem.target = self
        editMenu.addItem(findItem)

        // 显示
        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "显示")
        viewItem.submenu = viewMenu
        let foldItem = NSMenuItem(title: "折叠 / 展开目录", action: #selector(toggleSidebar(_:)), keyEquivalent: "l")
        foldItem.target = self
        viewMenu.addItem(foldItem)
        let themeItem = NSMenuItem(title: "切换深色 / 浅色", action: #selector(toggleTheme(_:)), keyEquivalent: "d")
        themeItem.target = self
        viewMenu.addItem(themeItem)

        // 窗口
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowsMenu = NSMenu(title: "窗口")
        windowItem.submenu = windowsMenu
        NSApplication.shared.windowsMenu = windowsMenu

        NSApplication.shared.mainMenu = mainMenu
    }

    @objc private func newWindow(_ sender: Any?) { _ = makeWindow(path: nil) }
    @objc private func openDocument(_ sender: Any?) { openNewWindowsWithPanel() }
    @objc private func focusSearch(_ sender: Any?) {
        focusedWC()?.eval("var s=document.getElementById('search');if(s){s.focus();s.select();}")
    }
    @objc private func toggleSidebar(_ sender: Any?) {
        focusedWC()?.eval("var b=document.getElementById('sideBtn');if(b){b.click();}")
    }
    @objc private func toggleTheme(_ sender: Any?) {
        focusedWC()?.eval("var b=document.getElementById('themeBtn');if(b){b.click();}")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
