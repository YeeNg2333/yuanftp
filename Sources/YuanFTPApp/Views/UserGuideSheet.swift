import SwiftUI
import YuanFTPCore

enum UserGuideTab: String, CaseIterable, Identifiable {
    case quickStart
    case interfaceMap
    case features
    case shortcuts

    var id: String { rawValue }
}

private enum GuideLocale {
    case zhHans
    case zhHant
    case en

    init(_ language: AppLanguage) {
        switch language {
        case .zhHans: self = .zhHans
        case .zhHant: self = .zhHant
        default: self = .en
        }
    }

    func pick(_ hans: String, _ hant: String, _ en: String) -> String {
        switch self {
        case .zhHans: return hans
        case .zhHant: return hant
        case .en: return en
        }
    }
}

struct UserGuideSheet: View {
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: UserGuideTab

    init(settings: AppSettings, initialTab: UserGuideTab = .quickStart) {
        self.settings = settings
        _selectedTab = State(initialValue: initialTab)
    }

    private var loc: GuideLocale {
        GuideLocale(settings.resolvedLanguage)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "book.pages.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                    Text(settings.t("guide.sheetTitle"))
                        .font(.title3.weight(.semibold))
                    Spacer()
                }
                Picker("", selection: $selectedTab) {
                    Text(settings.t("guide.tab.quickStart")).tag(UserGuideTab.quickStart)
                    Text(settings.t("guide.tab.interface")).tag(UserGuideTab.interfaceMap)
                    Text(settings.t("guide.tab.features")).tag(UserGuideTab.features)
                    Text(settings.t("guide.tab.shortcuts")).tag(UserGuideTab.shortcuts)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .quickStart:
                        quickStartContent
                    case .interfaceMap:
                        interfaceMapContent
                    case .features:
                        featuresContent
                    case .shortcuts:
                        shortcutsContent
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))

            Divider()

            HStack {
                Link(settings.t("legal.officialSite"), destination: URL(string: "https://www.qianyujinyuan.top/")!)
                    .font(.caption)
                Spacer()
                Button(settings.t("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 640, idealWidth: 720, maxWidth: 860, minHeight: 480, idealHeight: 590, maxHeight: 740)
    }

    // MARK: - Tab 1: Quick Start

    private var quickStartContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Hero Banner
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 52, height: 52)
                    Image(systemName: "arrow.left.arrow.right.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(loc.pick("3 步快速上手 YuanFTP", "3 步快速上手 YuanFTP", "Get Started in 3 Steps"))
                        .font(.headline)
                    Text(loc.pick(
                        "面向 Apple Silicon 原生优化的跨协议文件传输工具，免注册即享全功能。",
                        "專為 Apple Silicon 原生最佳化的跨協定檔案傳輸工具，免註冊即享全功能。",
                        "Native Apple Silicon multi-protocol transfer client — zero sign-in, full features out of the box."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    HStack(spacing: 5) {
                        ForEach(["FTP", "FTPS", "SFTP", "TFTP", "S3"], id: \.self) { proto in
                            Text(proto)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.10), in: Capsule())
                        }
                    }
                }
                Spacer()
            }
            .padding(14)
            .background(cardBackground)

            // Step 1
            quickStepCard(
                step: 1,
                color: .blue,
                title: loc.pick("连接服务器 · 自动适配编码与时区", "連線伺服器 · 自動適配編碼與時區", "Connect · Auto-Adapt Encoding & Timezone"),
                bullets: [
                    loc.pick("点击左侧「新建 / 快速连接」或按 ⌘N，输入主机、端口与凭据（密码安全保存在 macOS 钥匙串）。", "點擊左側「新建 / 快速連線」或按 ⌘N，輸入主機、連接埠與憑證（密碼安全儲存於鑰匙圈）。", "Click New Connection or press ⌘N to enter host and credentials (saved securely in Keychain)."),
                    loc.pick("连接后自动识别 UTF-8 / GBK / Big5 / Shift-JIS 编码、目录格式与服务器时区偏移。", "連線後自動辨識 UTF-8 / GBK / Big5 / Shift-JIS 編碼、目錄格式與時區。", "Auto-detects UTF-8 / GBK / Big5 / Shift-JIS, listing format, and timezone offset."),
                    loc.pick("遇到服务器空闲断线（421 / 451）时，会自动重连并恢复当前操作。", "遇到伺服器閒置斷線（421 / 451）時，會自動重連並恢復目前操作。", "Automatically reconnects after idle 421 / 451 drops.")
                ]
            ) {
                VStack(spacing: 6) {
                    diagramPill(icon: "plus.circle.fill", text: loc.pick("新建连接", "新建連線", "Connect"), color: .blue)
                    Image(systemName: "arrow.down").font(.system(size: 9)).foregroundStyle(.tertiary)
                    HStack(spacing: 4) {
                        miniChip("GBK/UTF-8", .blue)
                        miniChip("MLSD/DOS", .indigo)
                    }
                    HStack(spacing: 4) {
                        miniChip(loc.pick("UTC→本机", "UTC→本機", "UTC→Local"), .teal)
                        miniChip(loc.pick("421 自动重连", "421 自動重連", "Auto-Retry"), .green)
                    }
                }
            }

            // Step 2
            quickStepCard(
                step: 2,
                color: .teal,
                title: loc.pick("双栏互拖 · 支持直接拖进访达下载", "雙欄互拖 · 支援直接拖進 Finder 下載", "Dual-Pane & Drag Straight to Finder"),
                bullets: [
                    loc.pick("左右两栏均支持最多 4 个独立窗格（单击 + 立即弹出快捷选择），拖动中间分割线实时缩放。", "左右兩欄均支援最多 4 個獨立窗格（單擊 + 立即彈出快速選擇）。", "Open up to 4 independent panes per side; click + for instant quick-select."),
                    loc.pick("文件可拖到对方列表、具体子文件夹行或路径面包屑层级上，松开即上传 / 下载。", "檔案可拖到對方清單、子資料夾列或路徑麵包屑層級上直接傳輸。", "Drop onto lists, subfolder rows, or breadcrumb segments to transfer into exact targets."),
                    loc.pick("也可直接把远端文件或文件夹拖进 macOS 访达窗口，真实下载到目标目录。", "也可直接將遠端檔案或資料夾拖進 macOS Finder 視窗，真實下載至目標目錄。", "Drag remote files or folders directly into any Finder window for real downloads.")
                ]
            ) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        miniPaneBox(title: loc.pick("本机", "本機", "Local"), icon: "macbook", color: .secondary)
                        VStack(spacing: 1) {
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.blue)
                            Image(systemName: "arrow.left").font(.system(size: 9, weight: .bold)).foregroundStyle(.teal)
                        }
                        miniPaneBox(title: loc.pick("远端", "遠端", "Remote"), icon: "externaldrive.connected.to.line.below", color: .teal)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 9)).foregroundStyle(.orange)
                        diagramPill(icon: "folder.fill", text: loc.pick("拖至访达直接下载", "拖至 Finder 直接下載", "Drop to Finder"), color: .orange)
                    }
                }
            }

            // Step 3
            quickStepCard(
                step: 3,
                color: .orange,
                title: loc.pick("订阅文件夹更新 · 连接即推送变动", "訂閱資料夾更新 · 連線即推送變動", "Subscribe Folders · Push Updates on Connect"),
                bullets: [
                    loc.pick("在远端目录或全局搜索中右键任意文件夹 → 选择「订阅此文件夹更新」（文件夹旁显示橙色铃铛）。", "在遠端目錄或全域搜尋中右鍵任意資料夾 → 選擇「訂閱此資料夾更新」。", "Right-click any remote folder and choose Subscribe to Folder Updates."),
                    loc.pick("下次连接服务器时，无需手动点进该目录，后台会自动对比快照并弹出变更明细。", "下次連線伺服器時，無需點進該目錄，背景會自動對比快照並彈出變更明細。", "Next time you connect, YuanFTP checks it in the background and pushes changes immediately."),
                    loc.pick("点「打开目录」「一键下载全部更新」或「已知晓」即可完成跟进；未查看的更新跨重启保留。", "點「打開目錄」「一鍵下載全部更新」或「已知曉」即可跟進，未查看的變動跨重啟保留。", "Jump in, download all changes, or mark seen; unread diffs persist across restarts.")
                ]
            ) {
                VStack(spacing: 6) {
                    diagramPill(icon: "bell.fill", text: loc.pick("右键 → 订阅更新", "右鍵 → 訂閱更新", "Subscribe Folder"), color: .orange)
                    Image(systemName: "arrow.down").font(.system(size: 9)).foregroundStyle(.tertiary)
                    HStack(spacing: 4) {
                        miniChip(loc.pick("+2 新增", "+2 新增", "+2 New"), .green)
                        miniChip(loc.pick("~1 修改", "~1 修改", "~1 Edit"), .orange)
                        miniChip(loc.pick("−1 删除", "−1 刪除", "−1 Del"), .red)
                    }
                    miniChip(loc.pick("未进目录即推送弹窗", "未進目錄即推送彈窗", "Auto-Push Popup"), .blue)
                }
            }
        }
    }

    // MARK: - Tab 2: Interface Map

    private var interfaceMapContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc.pick("单栏极简导航胶囊图解", "單欄極簡導覽膠囊圖解", "Single-Bar Navigation Capsule"))
                    .font(.headline)
                Text(loc.pick(
                    "参考 macOS 访达设计，把返回、切换、路径、检索、多开与折叠菜单整合进一条清爽的胶囊栏。",
                    "參考 macOS Finder 設計，將返回、切換、路徑、檢索、多開與摺疊選單整合為一條清爽膠囊欄。",
                    "Inspired by macOS Finder: history, switcher, breadcrumbs, search, new pane, and actions in one capsule."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)

                // Mock Finder Nav Capsule
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        labeledControl(num: "①") {
                            HStack(spacing: 3) {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        labeledControl(num: "②") {
                            Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Color.accentColor)
                        }
                        labeledControl(num: "③", flexible: true) {
                            HStack(spacing: 3) {
                                Text("Macintosh HD").font(.caption).foregroundStyle(.secondary)
                                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 5)).foregroundStyle(.tertiary)
                                Text("Users").font(.caption).foregroundStyle(.secondary)
                                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 5)).foregroundStyle(.tertiary)
                                Text("Downloads").font(.caption.weight(.semibold))
                                Spacer(minLength: 4)
                            }
                        }
                        labeledControl(num: "④") {
                            Image(systemName: "magnifyingglass").font(.system(size: 11))
                        }
                        labeledControl(num: "⑤") {
                            Image(systemName: "bell.badge.fill").font(.system(size: 10.5)).foregroundStyle(.orange)
                        }
                        labeledControl(num: "⑥") {
                            Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                        }
                        labeledControl(num: "⑦") {
                            Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5))

                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                        legendItem("①", loc.pick("后退 / 前进历史", "後退 / 前進紀錄", "Back / Forward History"))
                        legendItem("②", loc.pick("快速切换目录或服务器书签", "快速切換目錄或伺服器書籤", "Quick Folder / Server Switcher"))
                        legendItem("③", loc.pick("面包屑路径（点击右侧空白手输路径）", "麵包屑路徑（點擊右側空白手輸路徑）", "Breadcrumbs (tap blank space to edit)"))
                        legendItem("④", loc.pick("展开当前筛选，点「全局」并列打开全局搜索", "展開目前篩選，點「全域」開啟全域搜尋", "Filter inline or launch Global Search"))
                        legendItem("⑤", loc.pick("订阅文件夹推送入口（橙色角标表示有更新）", "訂閱資料夾推送入口（橙色角標表示有更新）", "Subscribed folder push center"))
                        legendItem("⑥", loc.pick("单击立即弹出快捷多开窗格（最多 4 个）", "單擊立即彈出快速多開窗格（最多 4 個）", "Single-click to open a new pane (max 4)"))
                        legendItem("⑦", loc.pick("更多操作：新建、隐藏文件、排序、编码、详情", "更多操作：新建、隱藏檔案、排序、編碼", "More: new folder, hidden files, sort, encoding"))
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .background(cardBackground)

            // Status Badges Legend
            VStack(alignment: .leading, spacing: 10) {
                Text(loc.pick("文件列表徽章与状态说明", "檔案清單徽章與狀態說明", "List Badges & Indicators"))
                    .font(.headline)

                VStack(alignment: .leading, spacing: 8) {
                    badgeLegendRow(
                        badge: AnyView(Image(systemName: "bell.fill").font(.caption).foregroundStyle(.orange)),
                        title: loc.pick("已订阅更新", "已訂閱更新", "Subscribed"),
                        desc: loc.pick("每次连接服务器自动在后台对比此目录快照，未打开也会推送更新。", "每次連線伺服器自動在背景對比此目錄快照。", "Auto-checked in background on every connect.")
                    )
                    badgeLegendRow(
                        badge: AnyView(Text(settings.t("remote.badge.added")).font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Color.green, in: Capsule())),
                        title: loc.pick("新增项目", "新增項目", "Added Item"),
                        desc: loc.pick("相对上次访问/订阅基线快照新出现的文件或文件夹。", "相對上次訪問/訂閱基準快照新出現的檔案或資料夾。", "New since the last saved snapshot baseline.")
                    )
                    badgeLegendRow(
                        badge: AnyView(Text(settings.t("remote.badge.modified")).font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 1).background(Color.orange, in: Capsule())),
                        title: loc.pick("已修改文件", "已修改檔案", "Modified File"),
                        desc: loc.pick("文件大小或修改时间发生变化，可一键批量下载更新。", "檔案大小或修改時間發生變化。", "File size or modification timestamp changed.")
                    )
                    badgeLegendRow(
                        badge: AnyView(Text(settings.tf("remote.badge.childUpdates", 3)).font(.caption2.weight(.medium)).foregroundStyle(.green).padding(.horizontal, 5).padding(.vertical, 1).background(Color.green.opacity(0.14), in: Capsule())),
                        title: loc.pick("子目录更新提醒", "子目錄更新提醒", "Child Updates"),
                        desc: loc.pick("该文件夹内部存在新增或改动，会向上冒泡提示方便定位。", "該資料夾內部存在新增或變動，向上層提示。", "Nested subfolder updates bubbled up to parent.")
                    )
                    badgeLegendRow(
                        badge: AnyView(Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Color.accentColor)),
                        title: loc.pick("默认下载目标窗格", "預設下載目標窗格", "Default Download Pane"),
                        desc: loc.pick("多开本机窗格时，未指定目标的下载将自动落入此窗格。", "多開本機窗格時，未指定目標的下載會落入此窗格。", "Target pane for downloads when multiple local panes are open.")
                    )
                }
            }
            .padding(14)
            .background(cardBackground)
        }
    }

    // MARK: - Tab 3: Features

    private var featuresContent: some View {
        let cards: [(icon: String, color: Color, title: String, points: [String])] = [
            (
                "bell.badge.fill", .orange,
                loc.pick("文件夹更新订阅与快照", "資料夾更新訂閱與快照", "Folder Subscriptions & Snapshots"),
                [
                    loc.pick("右键任意远端目录即可订阅，连接后无需点进即推送变更。", "右鍵任意遠端目錄即可訂閱，連線後自動推送。", "Right-click any folder to get connect-time change alerts."),
                    loc.pick("支持新增子文件夹内文件递归检测与跨重启未读保留。", "支援新增子資料夾內檔案遞迴偵測與跨重啟保留。", "Detects files inside new subfolders; keeps unread diffs across restarts.")
                ]
            ),
            (
                "rectangle.split.2x2.fill", .blue,
                loc.pick("1–4 多窗格与记忆", "1–4 多窗格與記憶", "1–4 Multi-Pane Workspace"),
                [
                    loc.pick("本机与远端均支持同时打开 1–4 个独立窗格（并列/堆叠切换）。", "本機與遠端均支援同時打開 1–4 個獨立窗格。", "Open up to 4 independent panes on both local and remote sides."),
                    loc.pick("重启后自动恢复本机打开的目录及常用最近位置。", "重啟後自動恢復本機打開的目錄及常用最近位置。", "Remembers open local folders and recent MRU paths.")
                ]
            ),
            (
                "magnifyingglass.circle.fill", .purple,
                loc.pick("全局模糊搜索与目录大小", "全域模糊搜尋與目錄大小", "Global Fuzzy Search & Folder Sizes"),
                [
                    loc.pick("支持关键词、多词、子序列与中文拼音首字母秒搜。", "支援關鍵字、多詞與中文拼音首字母搜尋。", "Supports substring, multi-word, subsequence, and Pinyin matching."),
                    loc.pick("后台断点续建索引并自动缓存各层文件夹真实总大小。", "背景斷點續建索引並自動快取資料夾總大小。", "Resumable background index with cached recursive folder sizes."),
                    loc.pick("设置内二选一「自动最大化 / 手动并发数」，受限时自动降级并提示服务端原因。", "設定內二選一「自動最大化 / 手動並行數」，受限時自動降級並提示。", "Choose Auto-Maximize or Manual concurrency in Settings with server-limit alerts.")
                ]
            ),
            (
                "character.bubble.fill", .teal,
                loc.pick("智能编码、时区与防断线", "智慧編碼、時區與防斷線", "Smart Encoding, Timezone & Retry"),
                [
                    loc.pick("自动探测 UTF-8 / GBK / Big5 / Shift-JIS，兼容混合编码。", "自動偵測 UTF-8 / GBK / Big5 / Shift-JIS。", "Auto-detects UTF-8 / GBK / Big5 / Shift-JIS including mixed lines."),
                    loc.pick("自动校准 MDTM 时区偏移；遇 421 / 451 自动重连恢复。", "自動校準 MDTM 時區偏移；遇 421 / 451 自動重連。", "Calibrates MDTM timezone and recovers from 421 / 451 drops.")
                ]
            ),
            (
                "speedometer", .green,
                loc.pick("标准传输与多端点加速", "標準傳輸與多端點加速", "Standard & Multi-Endpoint Speed"),
                [
                    loc.pick("默认单连接稳定传输，底部状态栏可一键切换多端点并发。", "預設單連線穩定傳輸，底部欄可一鍵切換多端點。", "Stable single-connection default; toggle multi-endpoint on demand."),
                    loc.pick("大文件右键支持 2–8 路并发下载，服务端不支持自动回退。", "大檔案右鍵支援 2–8 路並行下載。", "2–8 parallel segments for large files with automatic fallback.")
                ]
            ),
            (
                "doc.text.magnifyingglass", .indigo,
                loc.pick("在线文本预览与编辑回传", "線上文字預覽與編輯回傳", "Online Preview & Edit"),
                [
                    loc.pick("双击或右键常见文本/代码文件可直接预览编辑并保存回传。", "雙擊或右鍵常見文字/程式碼檔案即可編輯回傳。", "Preview and edit text/code files directly with round-trip encoding."),
                    loc.pick("自动识别二进制文件并用系统默认应用安全打开。", "自動辨識二進位檔案並用系統預設應用開啟。", "Safely delegates binary files to default macOS apps.")
                ]
            ),
            (
                "externaldrive.connected.to.line.below", .cyan,
                loc.pick("全协议支持与钥匙串加密", "全協定支援與鑰匙圈加密", "Full Protocols & Keychain"),
                [
                    loc.pick("内置 FTP / FTPS（显式与隐式）/ SFTP / TFTP / S3 兼容存储。", "內建 FTP / FTPS / SFTP / TFTP / S3。", "Supports FTP, FTPS, SFTP, TFTP, and S3-compatible storage."),
                    loc.pick("免注册零遥测，凭据仅保存于本机 macOS Keychain。", "免註冊零遙測，憑證僅儲存於本機 Keychain。", "Zero sign-in, zero telemetry; credentials stay in local Keychain.")
                ]
            ),
            (
                "clock.arrow.circlepath", .gray,
                loc.pick("持久历史与隐藏垃圾过滤", "持久歷史與隱藏垃圾過濾", "History & Junk Upload Filter"),
                [
                    loc.pick("传输队列与通信日志永久保留，支持单条删除或一键清空。", "傳輸佇列與通訊日誌保留歷史，支援單筆刪除或清空。", "Persistent queue and logs with single-row delete or clear all."),
                    loc.pick("可在「设置」中开启/关闭上传自动跳过 .DS_Store 与 ._*。", "可在「設定」中開關上傳自動略過 .DS_Store 與 ._*。", "Toggle automatic .DS_Store / ._* filtering in Settings.")
                ]
            )
        ]

        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(card.color.opacity(0.14))
                                .frame(width: 28, height: 28)
                            Image(systemName: card.icon)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(card.color)
                        }
                        Text(card.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(card.points, id: \.self) { point in
                            HStack(alignment: .top, spacing: 5) {
                                Text("•").font(.caption).foregroundStyle(.secondary)
                                Text(point).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(cardBackground)
            }
        }
    }

    // MARK: - Tab 4: Shortcuts & Gestures

    private var shortcutsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc.pick("键盘快捷键", "鍵盤快速鍵", "Keyboard Shortcuts"))
                    .font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    shortcutRow("⌘ N", loc.pick("新建服务器连接", "新建伺服器連線", "New Connection"))
                    shortcutRow("⇧⌘ N", loc.pick("新开独立主窗口", "新開獨立主視窗", "New Window"))
                    shortcutRow("⌘ R", loc.pick("刷新当前远端目录", "重新整理目前遠端目錄", "Refresh Remote"))
                    shortcutRow("⇧⌘ F", loc.pick("打开/收起全局搜索", "開啟/收起全域搜尋", "Toggle Global Search"))
                    shortcutRow("⏎", loc.pick("确认输入路径或筛选", "確認輸入路徑或篩選", "Submit Path / Filter"))
                    shortcutRow("Esc", loc.pick("取消路径编辑 / 关闭弹窗", "取消路徑編輯 / 關閉彈窗", "Cancel Edit / Close Sheet"))
                }
            }
            .padding(14)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 10) {
                Text(loc.pick("常用鼠标手势与拖拽技巧", "常用滑鼠手勢與拖曳技巧", "Mouse & Drag-and-Drop Tips"))
                    .font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    gestureRow("hand.tap.fill", .blue, loc.pick("单击胶囊栏「+」", "單擊膠囊欄「+」", "Click \"+\" in Nav Capsule"), loc.pick("立即弹出常用位置、磁盘、子文件夹或书签快速多开。", "立即彈出常用位置、磁碟、子資料夾或書籤快速多開。", "Opens quick-select menu to add panes instantly."))
                    gestureRow("text.cursor", .indigo, loc.pick("点击路径右侧空白区", "點擊路徑右側空白區", "Click Blank Space in Path Bar"), loc.pick("切换为手动输入路径模式，支持 ~/ 缩写与回车直达。", "切換為手動輸入路徑模式，支援 ~/ 與 Enter 直達。", "Enters direct path input (supports ~/ and Enter)."))
                    gestureRow("arrow.up.and.down.and.arrow.left.and.right", .teal, loc.pick("拖拽到子文件夹行 / 访达", "拖曳至子資料夾列 / Finder", "Drag to Subfolder Row / Finder"), loc.pick("直接传进指定子目录，或拖至系统访达实现真实下载。", "直接傳入指定子目錄，或拖至系統 Finder 真實下載。", "Transfers into exact subfolders or downloads straight into Finder."))
                    gestureRow("bell.fill", .orange, loc.pick("右键远端文件夹", "右鍵遠端資料夾", "Right-Click Remote Folder"), loc.pick("选择「订阅此文件夹更新」，下次连接未进入也会主动推送。", "選擇「訂閱此資料夾更新」，下次連線自動推送。", "Subscribe to auto-compare and push changes on every connect."))
                    gestureRow("eye", .gray, loc.pick("本地「⋯」→ 是否显示隐藏文件", "本機「⋯」→ 是否顯示隱藏檔案", "Local \"⋯\" → Show Hidden Files"), loc.pick("勾选并显示睁眼图标时展示隐藏文件，取消时收起。", "勾選並顯示睜眼圖示時展示隱藏檔案。", "Native checkmark + eye / eye.slash toggle."))
                }
            }
            .padding(14)
            .background(cardBackground)
        }
    }

    // MARK: - Small Visual Primitives

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
    }

    private func quickStepCard<Diagram: View>(
        step: Int,
        color: Color,
        title: String,
        bullets: [String],
        @ViewBuilder diagram: () -> Diagram
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text("\(step)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(color, in: Circle())
                    Text(title)
                        .font(.callout.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(bullets, id: \.self) { b in
                        HStack(alignment: .top, spacing: 5) {
                            Text("•").font(.caption).foregroundStyle(.secondary)
                            Text(b).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            diagram()
                .padding(10)
                .frame(width: 208)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(color.opacity(0.28), lineWidth: 1))
        }
        .padding(14)
        .background(cardBackground)
    }

    private func diagramPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.caption2.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func miniChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
    }

    private func miniPaneBox(title: String, icon: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(color)
            Text(title).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.primary)
        }
        .frame(width: 66, height: 38)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.25), lineWidth: 1))
    }

    private func labeledControl<Content: View>(num: String, flexible: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 3) {
            Text(num)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.accentColor)
            content()
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: flexible ? .infinity : nil, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
    }

    private func legendItem(_ num: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(num).font(.caption2.weight(.bold)).foregroundStyle(Color.accentColor)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func badgeLegendRow(badge: AnyView, title: String, desc: String) -> some View {
        HStack(spacing: 10) {
            badge
                .frame(width: 82, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(desc).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack(spacing: 8) {
            Text(keys)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .frame(width: 68)
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func gestureRow(_ icon: String, _ color: Color, _ title: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(color)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(desc).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}
