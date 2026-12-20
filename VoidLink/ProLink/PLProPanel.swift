import SwiftUI
import UIKit

private let mint = Color(red:0.39, green:0.94, blue:0.76)
private let blue = Color(red:0.40, green:0.75, blue:1)
private let coral = Color(red:1, green:0.57, blue:0.36)
private let panel = Color(red:0.075, green:0.105, blue:0.145)
private let mist = Color(red:0.67, green:0.74, blue:0.82)
private extension PadKind {
    var color: Color { self == .left ? blue : self == .right ? coral : mint }
    var badge: String { self == .left ? "L" : self == .right ? "R" : "P" }
}
private extension View {
    func plate() -> some View {
        padding(16).frame(maxWidth:.infinity, alignment:.leading)
            .background(panel, in:RoundedRectangle(cornerRadius:20, style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(.white.opacity(0.09)))
    }
}

struct ProPanel: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("proLinkLetters") private var letters = false
    @AppStorage("proLinkStreamMotion") private var streamMotion = true
    @ObservedObject var hub: PadHub
    @SwiftUI.State private var showLog = false
    @SwiftUI.State private var log = ""
    private var players: [PlayerPad] { hub.players }
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 950
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    HStack(spacing:12) {
                        Image(systemName:"gamecontroller.fill").font(.title2)
                            .frame(width:48,height:48).background(mint, in:RoundedRectangle(cornerRadius:16)).foregroundColor(.black)
                        VStack(alignment:.leading,spacing:1) {
                            Text("ProLink").font(.system(size:28,weight:.bold,design:.rounded))
                            Text("Joy-Con 2 和 Pro 2").font(.caption).foregroundColor(mist)
                        }
                        Spacer()
                        Button { log = hub.diagnostics; showLog = true } label: {
                            Label("诊断",systemImage:"waveform.path.ecg").font(.subheadline.bold()).frame(minHeight:42)
                        }
                        Button { dismiss() } label: {
                            Image(systemName:"xmark.circle.fill").font(.title2).frame(width:42,height:42)
                        }.accessibilityLabel("关闭")
                    }
                    if wide {
                        HStack(alignment:.top,spacing:18) {
                            devices.frame(width:min(405,geo.size.width * 0.36))
                            outputs
                        }
                    } else {
                        devices
                        outputs
                    }
                }
                .padding(geo.size.width < 480 ? 14 : 24).frame(maxWidth:1420)
                .frame(maxWidth:.infinity)
            }.background(Color(red: 0.039, green: 0.060, blue: 0.083).ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .tint(mint)
        .onAppear {
            ProLinkBridge.shared.pauseForTesting(true)
            ProLinkBridge.setLetters(letters)
        }
        .onChange(of:letters) { ProLinkBridge.setLetters($0) }
        .onDisappear {
            hub.endScan()
            ProLinkBridge.shared.pauseForTesting(false)
        }
        .sheet(isPresented:$showLog) {
            NavigationStack {
                ScrollView { Text(log).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).padding() }
                    .navigationTitle("本次诊断")
                    .toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button("关闭") { showLog = false } }
                        ToolbarItem(placement:.confirmationAction) { ShareLink(item:log) }
                    }
            }
        }
    }
    private var devices: some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text("实体手柄").font(.headline)
                    Spacer()
                    Text("已连接 \(hub.liveCount) 只").font(.subheadline.bold()).foregroundColor(mint)
                }
                Text(hub.note).font(.subheadline).foregroundColor(mist).fixedSize(horizontal:false,vertical:true)
                Button {
                    if hub.scanning { hub.endScan() } else { hub.scan() }
                } label: {
                    Label(hub.scanning ? "停止搜索 · \(hub.remaining) 秒" : "搜索手柄",
                          systemImage:hub.scanning ? "stop.fill" : "antenna.radiowaves.left.and.right")
                        .font(.headline).frame(maxWidth:.infinity,minHeight:36)
                }.buttonStyle(.borderedProminent).foregroundColor(.black)
                if hub.sessions.isEmpty && !hub.saved.isEmpty && !hub.scanning {
                    HStack {
                        Button { hub.scan(resume:true) } label: {
                            Label("重连上次的手柄（\(hub.saved.count) 只）",systemImage:"arrow.clockwise")
                        }
                        Spacer()
                        Button("清除记录") { hub.forget() }.foregroundColor(mist)
                    }.font(.footnote).buttonStyle(.bordered)
                }
                Toggle("保持连接",isOn:$hub.keepAlive).font(.subheadline)
                if hub.scanning || hub.hits > 0 {
                    Text("蓝牙广播 \(hub.hits) 次   ·   任天堂 \(hub.nintendo) 次").font(.caption.monospacedDigit()).foregroundColor(mist)
                }
                ForEach(hub.choices) { candidate in
                    Divider()
                    HStack {
                        Badge(kind:candidate.model)
                        VStack(alignment:.leading,spacing:3) {
                            Text(candidate.model.name).font(.subheadline.bold())
                            Text("#\(candidate.suffix) · \(candidate.rssi.map { "\($0) dBm" } ?? "未知信号")")
                                .font(.caption).foregroundColor(mist)
                        }
                        Spacer()
                        Button("连接") { hub.connect(candidate) }.buttonStyle(.bordered)
                    }
                }
            }.plate()
            ForEach(hub.sessions) { link in
                DeviceCard(link:link, remove:{ hub.remove(link) })
            }
            if hub.sessions.isEmpty {
                VStack(alignment:.leading, spacing:14) {
                    Text("逐只配对").font(.headline)
                    ForEach(PadKind.allCases,id:\.self) { kind in
                        HStack(spacing:12) {
                            Badge(kind:kind)
                            VStack(alignment:.leading,spacing:3) {
                                Text(kind.name).font(.subheadline.bold())
                                Text(kind == .pro ? "按住顶部 USB-C 旁的 SYNC 键" : "从主机取下，按住 SL 和 SR 之间的 SYNC 键")
                                    .font(.caption).foregroundColor(mist)
                            }
                        }
                    }
                    Text("先断开 JoyLab 或其他主机。指示灯来回闪动后，在上方点连接。无需先在系统蓝牙中配对。")
                        .font(.footnote).foregroundColor(mist).fixedSize(horizontal:false,vertical:true)
                }.plate()
            }
        }
    }
    private var outputs: some View {
        let list = players
        return VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text("玩家输入").font(.headline)
                    Spacer()
                    Text("\(list.count) 个玩家位").font(.subheadline.bold()).foregroundColor(mint)
                }
                Picker("Joy-Con 模式",selection:$hub.joined) {
                    Text("左右合一").tag(true)
                    Text("各自独立").tag(false)
                }.pickerStyle(.segmented)
                Picker("ABXY 映射",selection:$letters) {
                    Text("物理布局").tag(false)
                    Text("同名映射").tag(true)
                }.pickerStyle(.segmented)
                Text(letters ? "按键按同名字母发送。" : "按位置发送，B → A、A → B、Y → X、X → Y。")
                    .font(.footnote).foregroundColor(mist)
                Toggle("串流使用手柄体感（PS 模式）",isOn:$streamMotion).font(.subheadline)
                Text("体感设置在下次串流生效。合一时优先使用右手柄体感，左右分别震动。")
                    .font(.footnote).foregroundColor(mist)
                Text("松开按键并关闭面板即可控制主机。此处测试期间暂停转发。")
                    .font(.footnote).foregroundColor(mist)
                Text(hub.joined ? "第一只左手柄和第一只右手柄合成一个双摇杆手柄。其余单只按横握处理，Pro 2 独立使用。" : "每只 Joy-Con 单独横握，SL / SR 朝上。单摇杆映射为左摇杆，Pro 2 独立使用。")
                    .font(.footnote).foregroundColor(mist).fixedSize(horizontal:false,vertical:true)
            }.plate()
            if list.isEmpty {
                VStack(spacing:14) {
                    HStack(spacing:14) {
                        miniPad(.left)
                        Image(systemName:hub.joined ? "plus" : "arrow.left.and.right").font(.headline).foregroundColor(mist)
                        miniPad(.right)
                    }
                    Text("等待手柄输入").font(.headline)
                    Text("连接后，这里会显示每个玩家的按键和摇杆。").font(.footnote).foregroundColor(mist).multilineTextAlignment(.center)
                }.padding(.vertical,32).frame(maxWidth:.infinity).plate()
            } else {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:274),spacing:12)],alignment:.leading,spacing:12) {
                    ForEach(list.indices,id:\.self) { i in PlayerCard(number:ProLinkBridge.shared.number(i),pad:list[i]) }
                }
            }
            Text("切到后台会断开连接。本机保存上次配对的设备标识和型号，方便整组重连。")
                .font(.caption).foregroundColor(mist).padding(.horizontal,6)
        }
    }
    private func miniPad(_ kind: PadKind) -> some View {
        VStack(spacing:14) {
            if kind == .left { Circle().fill(kind.color).frame(width:22,height:22) }
            Image(systemName:kind == .left ? "plus" : "circle.grid.2x2.fill").font(.title3.bold()).foregroundColor(kind.color)
            if kind == .right { Circle().fill(kind.color).frame(width:22,height:22) }
        }.frame(width:54,height:105).background(kind.color.opacity(0.12),in:Capsule())
            .overlay(Capsule().strokeBorder(kind.color.opacity(0.72),lineWidth:2))
    }
}
private struct Badge: View {
    let kind: PadKind
    var body: some View {
        Text(kind.badge).font(.system(.headline,design:.rounded).bold()).foregroundColor(kind.color)
            .frame(width:38,height:40).background(kind.color.opacity(0.14), in:RoundedRectangle(cornerRadius:12))
    }
}
private struct DeviceCard: View {
    let link: LabSession
    let remove: () -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Badge(kind:link.model)
                VStack(alignment:.leading,spacing:3) {
                    Text(link.model.name + " · " + link.suffix).font(.subheadline.bold())
                    Text(link.stale ? "等待输入" : link.stage.rawValue).font(.caption).foregroundColor(link.live ? mint : coral)
                }
                Spacer()
                Button(link.stage == .error ? "移除" : "断开", action:remove).buttonStyle(.bordered).tint(coral)
            }
            if link.stage == .live {
                Text("通道 \(link.channelName)  ·  \(Int(link.meter.rate.rounded())) Hz  ·  \(link.connectionMS ?? 0) ms  ·  \(link.signal ?? 0) dBm")
                    .font(.caption.monospacedDigit()).foregroundColor(mist)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:40),spacing:5)],spacing:5) {
                    ForEach(link.model.buttons,id:\.self) { key in
                        let held = link.frame.keys.contains(key)
                        let done = link.test.completed.contains(key)
                        Text(key.label).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                            .frame(maxWidth:.infinity,minHeight:28)
                            .foregroundColor(held ? .black : done ? mint : mist)
                            .background(held ? link.model.color : done ? mint.opacity(0.14) : .white.opacity(0.07), in: RoundedRectangle(cornerRadius:7))
                    }
                }
                HStack {
                    Text("已测 \(link.test.completed.count)/\(link.model.buttons.count) · \(link.test.recent.first ?? "请按键")")
                    Spacer()
                    Button("重置") { link.resetCheck() }
                }.font(.caption)
                HStack {
                    if link.model == .pro {
                        Button("左") { link.pulse(true,false) }.disabled(!link.motorReady)
                        Button("右") { link.pulse(false,true) }.disabled(!link.motorReady)
                    }
                    Button("震动") { link.pulse(true,true) }.disabled(!link.motorReady)
                    Button("停止") { link.pulse(false,false) }.disabled(!link.motorReady)
                    Button("静止校准") { link.zeroGyro() }.disabled(link.motion == nil)
                }.font(.footnote).buttonStyle(.bordered)
                Text(link.motorText).font(.caption).foregroundColor(mist)
                if let motion = link.motion {
                    Text(String(format:"加速度  %+.2f  %+.2f  %+.2f m/s²", motion.accel.x,motion.accel.y,motion.accel.z))
                        .font(.caption.monospacedDigit()).foregroundColor(mist)
                    Text(link.motionInfo).font(.caption).foregroundColor(mist)
                    Text(String(format:"陀螺仪  %+.1f  %+.1f  %+.1f °/s",motion.gyro.x,motion.gyro.y,motion.gyro.z))
                        .font(.caption.monospacedDigit()).foregroundColor(mist)
                    Text(link.calibrationText).font(.caption).foregroundColor(mist)
                }
            } else {
                Text(link.message).font(.footnote).foregroundColor(mist)
            }
        }.plate()
    }
}

struct ProSettingsButton: View {
    @SwiftUI.State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack {
                Image(systemName: "gamecontroller.fill")
                Text("ProLink · Joy-Con 2 / Pro 2").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold())
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .sheet(isPresented: $open) { ProPanel(hub: ProLinkBridge.shared.hub) }
    }
}
