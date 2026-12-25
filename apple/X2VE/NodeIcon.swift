import SwiftUI
import X2VEKit

/// A node's icon in the sidebar's thin-line style. V2EX has over 1,300 nodes, so the common ones are picked by hand:
/// a system symbol where one fits, or a short monogram for languages and brands that have none.
/// All others show their first character in an outline.
struct NodeIcon: View {
    let node: NodeRef

    var body: some View {
        Group {
            if let icon = Self.icons[node.name] {
                if icon.hasPrefix("=") {
                    Text(icon.dropFirst()).font(.system(size: 14, weight: .medium, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1)
                } else {
                    Image(systemName: icon).font(.system(size: 17)).minimumScaleFactor(0.7)
                }
            } else {
                Text(node.title.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()).font(.system(size: 11, weight: .medium))
                    .frame(width: 20, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(lineWidth: 1.3))
            }
        }
        .foregroundStyle(Color.ink).frame(width: 26, height: 26).accessibilityHidden(true)
    }

    /// Node name to symbol, or to "=" and a monogram.
    static let icons: [String: String] = {
        var icons: [String: String] = [:]
        for line in table.split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            for name in words.dropFirst() { icons[name] = words[0] }
        }
        return icons
    }()

    /// Each line: the icon, then the nodes that use it. Symbols must exist in iOS 17; scripts/check-icons.py checks that.
    /// Apple reserves some symbols for its own products, so safari, homekit and the like must not stand for others.
    private static let table = """
    questionmark.bubble qna
    arrow.triangle.2.circlepath all4all exchange
    chevron.left.forwardslash.chevron.right programmer
    briefcase jobs
    sparkle.magnifyingglass share
    paintbrush create
    apple.logo apple
    person.2 career
    macwindow macos
    circle.dotted pointless
    wifi bb
    megaphone promotions
    flame flamewar
    drop flood
    iphone iphone
    leaf life
    lock.rectangle.stack chamber
    exclamationmark.bubble gts
    laptopcomputer mbp macbook mba thinkpad surface dell
    doc.text cv
    server.rack vps server linode
    terminal linux bash powershell ssh
    shippingbox outsourcing
    envelope.open in
    lightbulb ideas
    cpu hardware amd nvidia
    cloud cloud aws azure openstack
    brain.head.profile openai
    paperplane shadowsocks telegram
    chart.bar survey
    car.2 cosub
    rectangle.split.2x2 windows
    building.columns beijing
    message wechat
    at dn
    gear ios
    cloud.sun random
    globe internet global
    bubble.left.and.bubble.right v2ex
    lock.shield vpn wg
    building.2 shanghai shenzhen guangzhou hongkong
    hammer idev xcode
    chart.line.uptrend.xyaxis invest stock
    magnifyingglass google bing
    gift free
    rectangle.3.group fe webdev
    quote.bubble autistic
    gamecontroller games igame
    car car
    moon.stars afterdark
    externaldrive.connected.to.line.below nas synology
    tag deals
    water.waves hangzhou xiamen qingdao
    network dns ipv6
    safari safari
    menubar.rectangle browsers
    =Ch chrome
    =Fx firefox
    =Ed edge
    tray sandbox
    wifi.router router openwrt
    ipad ipad ipados
    lock security
    graduationcap newbie edu u
    cart jd taobao mmm amazon
    text.bubble feedback
    music.note music
    heart.text.square fit
    heart libido love
    airplane travel
    wrench.and.screwdriver webmaster software devops
    pawprint chengdu pet
    person.3 tuan
    icloud icloud
    bitcoinsign.circle bitcoin
    film movie
    applewatch watch
    calendar monthly
    asterisk claude claudecode
    curlybraces programming coding
    shippingbox.and.arrow.backward docker
    n.square nginx
    m.square xiaomi miui
    archivebox closed reprocess
    pencil.and.ruler design designer
    house.and.flag remote
    arrow.triangle.branch github git gitlab
    cylinder.split.1x2 db
    cylinder mysql postgresql mongodb redis oracle
    keyboard mechanical ime rime
    chevron.left.slash.chevron.right vscode
    bubble.left.and.text.bubble.right babel
    waveform.path.ecg surge
    creditcard creditcard alipay paypal pay stripe
    tv tv
    fork.knife taste
    play.rectangle youtube bilibili netflix
    camera photograph
    sun.max solana
    square.and.pencil blog writing blogger
    helm k8s
    book reading kindle
    cup.and.saucer wtf coffee pm
    checkmark.shield ssl yubikey
    arcade.stick.console steam consoles
    cable.connector accessory
    lock.open opensource
    atom react
    macmini macmini
    desktopcomputer computers imac
    g.circle gae
    centsign.circle crypto web3
    person.badge.plus meet
    link blockchain
    fork.knife.circle fanfou
    text.justify wordpress markdown
    square.grid.2x2 microsoft
    gearshape.2 tech
    dpad switch
    brain ml aigc nlp tensorflow
    list.bullet.rectangle vxna
    headphones earphone
    paintpalette css
    bird twitter
    camera.macro huawei
    apple.terminal codex
    2.circle 2018 2019 2015
    point.3.connected.trianglepath.dotted cdn
    bolt.car ev tesla
    cursorarrow cursor
    appletv appletv
    puzzlepiece gamedev
    chart.pie business
    paintbrush.pointed remodel
    drop.circle faucet
    function algorithm math
    figure.and.child.holdinghands baby
    questionmark.circle zhihu naq
    character.book.closed en pronunciation x
    app.badge appstore
    memorychip localllm ssd
    flag starter
    shield lol 5v5
    cloud.bolt cloudflare
    person.crop.circle.badge.checkmark agent
    wand.and.stars vibecoding
    airplane.departure copilot immigration visa
    swift swift
    circle.hexagongrid pi
    antenna.radiowaves.left.and.right 4g 5g
    cube minecraft
    sparkles gemini
    mountain.2 chongqing kunming
    theatermasks acg zh2
    pawprint.circle openclaw
    flame.circle diablo3
    playstation.logo ps4 ps5 ps3
    sun.horizon lifestyle lohas beforesunrise
    stethoscope ifix
    house smarthome
    text.alignleft sublime editors
    eye weibo
    soccerball soccer
    globe.asia.australia jp
    shippingbox.circle dropbox
    magnifyingglass.circle elasticsearch
    text.magnifyingglass seo re
    candybarphone nexus pixel meizu smartisan smartisanos samsung
    tree nanjing suzhou changsha zhengzhou wuhan
    bicycle bike bicycle
    textformat typography
    figure.run running
    note.text evernote notion
    building inc
    arrow.left.arrow.right http
    book.closed diary
    map dota
    fleuron xian
    curlybraces.square api
    airpodspro airpods
    dumbbell fitness
    face.dashed jiong however
    mic podcast
    dot.radiowaves.up.forward rss
    ear gossip
    square.stack.3d.up vmware virtualbox
    arrowtriangle.right play
    dollarsign.circle adsense forex sidehustle
    video video ffmpeg
    apps.iphone mobiledev
    waveform spotify
    person.crop.square isv
    moon dream
    opticaldisc retro
    doc.richtext msoffice
    command alfred
    scope bf3 overwatch
    globe.europe.africa wow
    checklist weekly gtd
    macpro.gen3 macpro
    gearshape os
    eyes show
    trash aislop
    person.2.circle facebook
    photo sd photoshop adobe
    hare fir
    sportscourt sports
    person.wave.2 wwdc
    computermouse logitech
    globe.americas us
    visionpro vr
    memorychip.fill embedded
    ipod ipod itunes
    questionmark.app offworld
    airplane.circle drones dji
    banknote eco
    camera.circle instagram
    list.star skills
    sensor.tag.radiowaves.forward iot
    figure.hiking outdoor
    face.smiling.inverse fml
    e.circle ethereum
    exclamationmark.triangle nsfw ohno
    heart.slash imperfect
    building.2.crop.circle sae
    shield.lefthalf.filled coc
    globe.central.south.asia sc2
    tornado tornado
    =At atom
    =Dev dev
    =Py python
    =An android
    =Jv java
    =PHP php
    =Go go
    =JS js
    =No nodejs
    =Vu vue
    =JB jetbrains
    =C c
    =C++ cpp
    =C# csharp
    =Vi vim
    =Ub ubuntu
    =Dj django
    =Rs rust
    =Fl flutter
    =<> html
    =.N dotnet
    =Rb ruby ror
    =TS typescript
    =Ng angular
    =Kt kotlin
    =Fk flask
    =Ce centos
    =De debian
    =Ar arch
    =Em emacs
    =DS deepseek
    =Qt qt
    =jQ jquery
    =El electron
    =Nx nextjs
    =LC leetcode
    =So sony
    =Hx hexo
    =Un unity
    =Re reddit
    =W wikipedia
    """
}
