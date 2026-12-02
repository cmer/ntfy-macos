/// ntfy treats tags that match an emoji shortcode as emoji and prepends them to
/// the title. This is the commonly used subset of the gemoji table ntfy uses.
enum Emoji {
    /// Tags that mark a failure. They make a message an alert even at normal priority.
    static let alertTags: Set<String> = ["x", "rotating_light", "no_entry", "sos", "skull", "fire", "stop_sign"]

    static let shortcodes: [String: String] = [
        "+1": "👍", "thumbsup": "👍", "-1": "👎", "thumbsdown": "👎",
        "white_check_mark": "✅", "heavy_check_mark": "✔️", "ballot_box_with_check": "☑️",
        "x": "❌", "negative_squared_cross_mark": "❎", "warning": "⚠️", "rotating_light": "🚨",
        "no_entry": "⛔", "no_entry_sign": "🚫", "stop_sign": "🛑", "sos": "🆘", "skull": "💀",
        "fire": "🔥", "boom": "💥", "zap": "⚡", "construction": "🚧",
        "information_source": "ℹ️", "question": "❓", "exclamation": "❗", "bangbang": "‼️",
        "tada": "🎉", "partying_face": "🥳", "confetti_ball": "🎊", "sparkles": "✨", "star": "⭐",
        "trophy": "🏆", "medal": "🏅", "checkered_flag": "🏁", "triangular_flag_on_post": "🚩",
        "rocket": "🚀", "bell": "🔔", "no_bell": "🔕", "loudspeaker": "📢", "mega": "📣",
        "bug": "🐛", "wrench": "🔧", "hammer": "🔨", "hammer_and_wrench": "🛠️", "gear": "⚙️",
        "computer": "💻", "desktop_computer": "🖥️", "keyboard": "⌨️", "floppy_disk": "💾",
        "cd": "💿", "dvd": "📀", "package": "📦", "inbox_tray": "📥", "outbox_tray": "📤",
        "email": "📧", "envelope": "✉️", "incoming_envelope": "📨", "mailbox": "📫",
        "calendar": "📅", "date": "📅", "alarm_clock": "⏰", "hourglass": "⌛", "stopwatch": "⏱️",
        "timer_clock": "⏲️", "lock": "🔒", "unlock": "🔓", "key": "🔑", "shield": "🛡️",
        "house": "🏠", "house_with_garden": "🏡", "door": "🚪", "camera": "📷", "video_camera": "📹",
        "bulb": "💡", "battery": "🔋", "electric_plug": "🔌", "thermometer": "🌡️",
        "sunny": "☀️", "cloud": "☁️", "umbrella": "☂️", "snowflake": "❄️", "droplet": "💧",
        "chart_with_upwards_trend": "📈", "chart_with_downwards_trend": "📉", "bar_chart": "📊",
        "moneybag": "💰", "dollar": "💵", "credit_card": "💳", "shopping_cart": "🛒",
        "truck": "🚚", "car": "🚗", "airplane": "✈️", "globe_with_meridians": "🌐", "link": "🔗",
        "memo": "📝", "pencil2": "✏️", "page_facing_up": "📄", "clipboard": "📋", "pushpin": "📌",
        "mag": "🔍", "eyes": "👀", "heart": "❤️", "broken_heart": "💔", "wave": "👋", "clap": "👏",
        "muscle": "💪", "pray": "🙏", "robot": "🤖", "ghost": "👻", "poop": "💩", "cat": "🐱",
        "dog": "🐶", "octopus": "🐙", "whale": "🐳", "penguin": "🐧", "coffee": "☕",
        "beer": "🍺", "pizza": "🍕", "gift": "🎁", "birthday": "🎂", "phone": "☎️", "iphone": "📱",
        "satellite": "📡", "musical_note": "🎵", "headphones": "🎧", "recycle": "♻️",
        "arrow_up": "⬆️", "arrow_down": "⬇️", "arrows_counterclockwise": "🔄", "ok": "🆗", "new": "🆕",
        "red_circle": "🔴", "orange_circle": "🟠", "yellow_circle": "🟡", "green_circle": "🟢",
        "large_blue_circle": "🔵", "purple_circle": "🟣", "white_circle": "⚪", "black_circle": "⚫",
        "smile": "😄", "slightly_smiling_face": "🙂", "grinning": "😀", "joy": "😂", "cry": "😢",
        "rage": "😡", "scream": "😱", "thinking": "🤔", "sleeping": "😴", "zzz": "💤",
    ]
}
