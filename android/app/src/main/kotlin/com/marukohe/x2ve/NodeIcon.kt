package com.marukohe.x2ve

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.marukohe.x2ve.core.NodeRef

/**
 * A node's icon in the sidebar's thin-line style. V2EX has over 1,300 nodes, so the common ones are picked by hand:
 * a symbol where one fits, or a short monogram for languages and brands that have none.
 * All others show their first character in an outline.
 */
@Composable
fun NodeIcon(node: NodeRef) {
    Box(Modifier.size(26.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        val icon = icons[node.name]
        when {
            icon == null -> Box(Modifier.size(20.dp).border(1.3.dp, Palette.ink, RoundedCornerShape(6.dp)), contentAlignment = Alignment.Center) {
                Mark(node.title.trim().take(1).uppercase(), 11)
            }
            icon.startsWith("=") -> Mark(icon.drop(1), if (icon.length > 3) 11 else 14)
            else -> Symbol(icon, 21)
        }
    }
}

/** The size is fixed, like the icons it stands beside. */
@Composable
private fun Mark(text: String, size: Int) = Text(text, color = Palette.ink, maxLines = 1, softWrap = false,
    style = TextStyle(fontSize = fixed(size), fontWeight = FontWeight.Medium, letterSpacing = (-0.02).em))

/** Node name to symbol, or to "=" and a monogram. */
private val icons: Map<String, String> by lazy {
    table.trim().lines().flatMap { line -> line.trim().split(' ').let { words -> words.drop(1).map { it to words[0] } } }.toMap()
}

/** Each line: the icon, then the nodes that use it. After changing it, run scripts/icons.py. */
private const val table = """
    contact_support qna
    sync all4all exchange
    code programmer
    work jobs
    search_insights share
    brush create
    nutrition apple
    group career
    web_asset macos
    blur_circular pointless
    wifi bb
    campaign promotions
    local_fire_department flamewar
    water_drop flood
    smartphone iphone
    eco life
    lock_clock chamber
    sms_failed gts
    laptop_mac mbp macbook mba thinkpad surface dell
    description cv
    dns vps server linode
    terminal linux bash powershell ssh codex
    package_2 outsourcing
    drafts in
    lightbulb ideas
    memory hardware amd nvidia
    cloud cloud aws azure openstack
    neurology openai
    send shadowsocks telegram
    bar_chart survey
    local_taxi cosub
    grid_view windows
    account_balance beijing
    chat_bubble wechat
    alternate_email dn
    settings ios os
    partly_cloudy_day random
    language internet global
    forum v2ex
    encrypted vpn wg
    apartment shanghai shenzhen guangzhou hongkong
    construction idev xcode
    trending_up invest stock
    search google bing
    redeem free
    dashboard fe webdev
    maps_ugc autistic
    sports_esports games igame
    directions_car car
    bedtime afterdark
    storage nas synology
    sell deals
    waves hangzhou xiamen qingdao
    lan dns ipv6
    explore safari
    tab browsers
    =Ch chrome
    =Fx firefox
    =Ed edge
    inbox sandbox
    router router openwrt
    tablet ipad ipados
    lock security
    school newbie edu u
    shopping_cart jd taobao mmm amazon
    chat feedback
    music_note music
    monitor_heart fit
    favorite libido love
    flight travel
    build webmaster software devops
    pets chengdu pet openclaw
    groups tuan
    cloud_circle icloud
    currency_bitcoin bitcoin
    movie movie
    watch watch
    calendar_month monthly
    emergency claude claudecode
    data_object programming coding
    deployed_code docker minecraft
    =Ng nginx angular
    =Mi xiaomi miui
    archive closed reprocess
    design_services design designer
    home_work remote
    account_tree github git gitlab
    database db mysql postgresql mongodb redis oracle
    keyboard mechanical ime rime
    integration_instructions vscode
    translate babel
    ecg_heart surge
    credit_card creditcard alipay paypal pay stripe
    tv tv
    restaurant taste
    smart_display youtube bilibili netflix
    photo_camera photograph
    sunny solana
    edit_square blog writing blogger
    sailing k8s
    menu_book reading kindle
    coffee wtf coffee pm
    verified_user ssl yubikey
    joystick steam consoles
    cable accessory
    lock_open opensource
    experiment react
    desktop_mac macmini
    desktop_windows computers imac
    =GAE gae
    paid crypto web3
    person_add meet
    link blockchain
    ramen_dining fanfou
    article wordpress markdown
    window microsoft
    manufacturing tech
    gamepad switch
    psychology ml aigc nlp tensorflow
    list_alt vxna
    headphones earphone
    palette css
    flutter_dash twitter
    filter_vintage huawei
    history 2018 2019 2015
    hub cdn
    electric_car ev tesla
    arrow_selector_tool cursor
    connected_tv appletv
    extension gamedev
    pie_chart business
    format_paint remodel
    humidity_mid faucet
    function algorithm math
    child_care baby
    help zhihu naq
    dictionary en pronunciation x
    apps appstore
    memory_alt localllm ssd
    flag starter
    shield lol 5v5
    thunderstorm cloudflare
    support_agent agent
    wand_stars vibecoding
    flight_takeoff copilot immigration visa
    =Sw swift
    hive pi
    cell_tower 4g 5g
    stars_2 gemini
    landscape chongqing kunming
    theater_comedy acg zh2
    whatshot diablo3
    stadia_controller ps4 ps5 ps3
    wb_twilight lifestyle lohas beforesunrise
    stethoscope ifix
    home smarthome
    notes sublime editors
    visibility weibo
    sports_soccer soccer
    globe_asia jp
    inventory_2 dropbox
    manage_search elasticsearch
    find_in_page seo re
    mobile nexus pixel meizu smartisan smartisanos samsung
    park nanjing suzhou changsha zhengzhou wuhan
    pedal_bike bike bicycle
    match_case typography
    directions_run running
    sticky_note_2 evernote notion
    domain inc
    swap_horiz http
    book diary
    map dota
    temple_buddhist xian
    api api
    earbuds airpods
    fitness_center fitness
    sentiment_neutral jiong however
    mic podcast
    rss_feed rss
    hearing gossip
    layers vmware virtualbox
    play_arrow play
    monetization_on adsense forex sidehustle
    videocam video ffmpeg
    app_shortcut mobiledev
    graphic_eq spotify
    account_box isv
    dark_mode dream
    album retro
    news msoffice
    keyboard_command_key alfred
    target bf3 overwatch
    globe wow
    checklist weekly gtd
    host macpro
    preview show
    delete aislop
    supervised_user_circle facebook
    image sd photoshop adobe
    cruelty_free fir
    stadium sports
    record_voice_over wwdc
    mouse logitech
    public us
    view_in_ar vr
    developer_board embedded
    music_video ipod itunes
    rocket_launch offworld
    toys_fan drones dji
    payments eco
    camera instagram
    checklist_rtl skills
    sensors iot
    hiking outdoor
    sentiment_dissatisfied fml
    currency_exchange ethereum
    warning nsfw ohno
    heart_broken imperfect
    location_city sae
    security coc
    travel_explore sc2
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
