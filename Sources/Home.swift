import SwiftUI
import AppKit

extension Site {
    var tint: Color {
        switch self {
        case .red: return Color(red: 0.96, green: 0.16, blue: 0.31)
        case .douyin: return Color(nsColor: .labelColor)
        case .bili: return Color(red: 0.02, green: 0.63, blue: 0.88)
        }
    }
}

private struct ActionStyle: ButtonStyle {
    var primary = false
    var compact = false
    @Environment(\.isEnabled) var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        let bg = primary ? Color.ocean : Color.primary.opacity(hovered ? 0.085 : 0)
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Color.white : (hovered ? Color.primary : Color.secondary))
            .padding(.horizontal, primary ? 16 : (compact ? 6 : 9))
            .frame(height: primary ? 34 : (compact ? 25 : 30))
            .background(bg, in: RoundedRectangle(cornerRadius: primary ? 10 : 7, style: .continuous))
            .brightness(primary && hovered ? 0.046 : 0)
            .opacity(!enabled ? 0.48 : (configuration.isPressed ? 0.69 : 1))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

private struct QuietIcon: View {
    let icon: String
    let hint: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 14)
        }.buttonStyle(ActionStyle(compact: true)).help(hint).accessibilityLabel(hint)
    }
}

struct Home: View {
    @ObservedObject var model: QueueModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var editing: Bool
    private var dark: Bool { scheme == .dark }
    private var background: Color { dark ? Color(white: 0.12) : Color(red: 0.964, green: 0.97, blue: 0.982) }
    private var surface: Color { dark ? Color(white: 0.173) : .white }
    private var mainBlue: Color { dark ? .sky : .ocean }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 18)
            entry
            location.padding(.top, 8)
            HStack(spacing: 7) {
                Text("下载列表").font(.system(size: 14, weight: .semibold))
                if !model.items.isEmpty {
                    Text("\(model.items.count)").font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                }
                Spacer()
                if !model.message.isEmpty {
                    Text(model.message).font(.system(size: 12))
                        .foregroundStyle(mainBlue).lineLimit(1).help(model.message)
                }
                if model.clearable {
                    Button("清除记录") { model.clearFinished() }
                        .buttonStyle(ActionStyle(compact: true)).help("清除已结束的任务，保留本地视频")
                }
            }.frame(height: 27).padding(.top, 18).padding(.bottom, 8)
            if model.items.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.items) { item in
                            Row(item: item, model: model)
                            if item.id != model.items.last?.id {
                                Divider().padding(.leading, 65)
                            }
                        }
                    }
                }
                .background(surface)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.primary.opacity(0.065)))
            }
        }
        .padding(.top, 37).padding(.horizontal, 23).padding(.bottom, 20)
        .background {
            LinearGradient(colors: [mainBlue.opacity(dark ? 0.045 : 0.035), .clear],
                           startPoint: .topLeading, endPoint: .center)
                .background(background)
        }
        .tint(mainBlue)
        .sheet(item: $model.webItem) { item in
            WebAssist(link: item.link) { movie in
                model.retry(item.id, prepared: movie)
            }
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrandMark().frame(width: 36, height: 36)
                .shadow(color: Color.ocean.opacity(0.18), radius: 4, y: 2)
                .accessibilityHidden(true)
            Text("轻取").font(.system(size: 22, weight: .bold))
            Spacer()
            HStack(spacing: 14) {
                ForEach(Site.allCases, id: \.self) { site in
                    HStack(spacing: 5) {
                        Circle().fill(site.tint).frame(width: 6, height: 6)
                        Text(site.rawValue).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }.accessibilityElement(children: .ignore).accessibilityLabel("支持小红书、抖音和 B 站")
        }
    }

    private var entry: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $model.text)
                    .focused($editing)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("视频分享链接")
                    .onChange(of: model.text) { _, _ in model.message = "" }
                if model.text.isEmpty {
                    Text("粘贴视频链接或整段分享文案…").font(.system(size: 14))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .padding(.leading, 5).padding(.top, 1)
                        .allowsHitTesting(false)
                }
            }.padding(.top, 4).padding(.horizontal, 2)
            HStack(spacing: 1) {
                Button { model.paste(); editing = true } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                }.buttonStyle(ActionStyle()).help("从剪贴板追加链接")
                if !model.text.isEmpty {
                    Button("清空") { model.text = ""; editing = true }.buttonStyle(ActionStyle())
                }
                Spacer(minLength: 4)
                if Transcript.available {
                    Toggle("生成逐字稿", isOn: $model.autoTranscribe)
                        .toggleStyle(.checkbox).controlSize(.small)
                        .font(.system(size: 12, weight: .medium))
                        .help("视频保存后自动在本机转写，同名 TXT 保存在视频旁")
                    Menu {
                        Picker("转写语言", selection: $model.language) {
                            ForEach(TranscriptLanguage.allCases) { language in
                                Text(language.name).tag(language)
                            }
                        }.pickerStyle(.inline)
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.language.name).font(.system(size: 12, weight: .medium))
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(mainBlue)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .padding(.leading, 6).padding(.trailing, 12)
                    .accessibilityLabel("转写语言，" + model.language.name)
                    .help("选择视频里使用的语言。首次使用某种语言时，系统可能需要下载语音资源。")
                }
                Button {
                    model.enqueue()
                    editing = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.down.to.line").fontWeight(.semibold)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 9) {
                                Text("开始下载")
                                Text("⌘↩").font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.76))
                            }.fixedSize()
                            Text("开始下载").fixedSize()
                        }
                    }
                }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.return, modifiers: [.command])
            }
        }
        .padding(12).frame(height: 146)
        .background(surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .shadow(color: .black.opacity(dark ? 0.1 : 0.045), radius: 7, y: 3)
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .strokeBorder(editing ? mainBlue.opacity(0.43) : Color.primary.opacity(0.1), lineWidth: 1))
    }

    private var location: some View {
        HStack(spacing: 3) {
            Image(systemName: "folder").foregroundStyle(.secondary).padding(.trailing, 3)
            Text("保存到").foregroundStyle(.secondary)
            Button { model.chooseFolder() } label: {
                HStack(spacing: 4) {
                    Text(model.folderName).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
            }.buttonStyle(ActionStyle(compact: true)).help("更改保存位置\n" + model.folder.path)
            Spacer()
            Button("打开文件夹") { model.openFolder() }.buttonStyle(ActionStyle(compact: true))
        }.font(.system(size: 12)).padding(.leading, 3)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(mainBlue.opacity(0.105)).frame(width: 40, height: 32)
                    .rotationEffect(.degrees(-15)).offset(x: -6, y: -4)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(surface).frame(width: 41, height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(mainBlue.opacity(0.22), lineWidth: 1))
                    .overlay(Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(mainBlue.opacity(0.67)))
                    .rotationEffect(.degrees(7)).offset(x: 3, y: -1)
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 20, weight: .medium))
                    .symbolRenderingMode(.palette).foregroundStyle(.white, mainBlue)
                    .background(Circle().fill(surface).padding(-1.5)).offset(x: 21, y: 12)
            }.frame(height: 48).accessibilityHidden(true)
            Text("暂无下载任务").font(.system(size: 14, weight: .medium))
            Text(model.autoTranscribe ? "每条视频下载后，会在同一文件夹生成 TXT 逐字稿" : "可以一次粘贴多条链接，视频会依次下载")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surface.opacity(dark ? 0.47 : 0.57), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }
}

private struct Row: View {
    let item: DownloadItem
    @ObservedObject var model: QueueModel
    var body: some View {
        HStack(spacing: 12) {
            let tint = item.input.site.tint
            Text(item.input.site.rawValue)
                .font(.system(size: item.input.site == .red ? 11 : 12, weight: .semibold))
                .foregroundStyle(tint).frame(width: 42, height: 38)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title.isEmpty ? item.link.label : item.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .help(item.title.isEmpty ? item.link.label : item.title)
                HStack(spacing: 6) {
                    if (item.state == .running || item.state == .transcribing) && item.progress == nil {
                        ProgressView().controlSize(.mini)
                    } else if item.state == .done && !item.textError {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Text(item.detail).lineLimit(item.state == .failed || item.textError || item.hasTextWork ? 2 : 1)
                        .foregroundStyle(item.state == .failed || item.textError ? Color.orange : .secondary).help(item.detail)
                    if let fraction = item.progress, item.state == .running || item.state == .transcribing {
                        Spacer()
                        Text("\(min(99, Int(fraction * 100)))%").monospacedDigit().foregroundStyle(.secondary)
                    }
                }.font(.system(size: 11.5))
                if let progress = item.progress, item.state == .running || item.state == .transcribing {
                    ProgressView(value: progress).controlSize(.small)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                switch item.state {
                case .stopping, .stoppingText: ProgressView().controlSize(.small)
                case .running, .waiting:
                    QuietIcon(icon: "xmark.circle", hint: "取消下载") { model.cancel(item.id) }
                case .done, .waitingForText, .transcribing:
                    if item.hasTextWork {
                        QuietIcon(icon: "xmark.circle", hint: "只取消转写，保留视频") { model.cancel(item.id) }
                    } else if let txt = item.transcript {
                        Button("逐字稿") { model.show(txt, play: true) }
                            .buttonStyle(ActionStyle(compact: true)).help("打开 " + txt.lastPathComponent)
                        QuietIcon(icon: "doc.on.doc", hint: "复制逐字稿全文") { model.copyText(txt) }
                    } else if Transcript.available {
                        Button(item.textError ? "重试转写" : "生成逐字稿") { model.transcribe(item.id) }
                            .buttonStyle(ActionStyle(compact: true)).help("使用\(model.language.name)转写，无需重新下载")
                    }
                    if let file = item.file {
                        QuietIcon(icon: "play.fill", hint: "播放视频") { model.show(file, play: true) }
                        QuietIcon(icon: "magnifyingglass", hint: "在访达中显示") { model.show(file, play: false) }
                    }
                case .failed, .cancelled:
                    if item.state == .failed && item.detail != ClipError.pictures.message {
                        Button("网页辅助") { model.webItem = item }.buttonStyle(ActionStyle(compact: true))
                            .help("在平台网页打开视频，按需要登录后读取")
                    }
                    QuietIcon(icon: "arrow.clockwise", hint: "重试") { model.retry(item.id) }
                    QuietIcon(icon: "xmark", hint: "移除记录") { model.cancel(item.id) }
                }
            }
        }
        .padding(.horizontal, 13).frame(height: 70)
    }
}
