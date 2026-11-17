/// Brands, acronyms, names, weekdays and months get their proper capitals.
///
/// Only all-lowercase words are touched, so casing the speech engine already chose is kept.
/// Words that are also ordinary English ("zoom", "slack", "pin") need a clue from their neighbours.
struct CapitalisationRule {
    /// The one editable list. Key is the lowercase spoken form.
    static let always: [String: String] = [
        // Brands and products
        "iphone": "iPhone", "ipad": "iPad", "macbook": "MacBook", "imac": "iMac", "macos": "macOS",
        "ios": "iOS", "airpods": "AirPods", "github": "GitHub", "gitlab": "GitLab", "whatsapp": "WhatsApp",
        "youtube": "YouTube", "linkedin": "LinkedIn", "instagram": "Instagram", "facebook": "Facebook",
        "twitter": "Twitter", "tiktok": "TikTok", "google": "Google", "gmail": "Gmail", "figma": "Figma",
        "xcode": "Xcode", "chatgpt": "ChatGPT", "openai": "OpenAI", "anthropic": "Anthropic",
        "telegram": "Telegram", "discord": "Discord", "netflix": "Netflix", "spotify": "Spotify",
        "microsoft": "Microsoft", "android": "Android", "razorpay": "Razorpay", "paytm": "Paytm",
        "flipkart": "Flipkart", "swiggy": "Swiggy", "zomato": "Zomato", "uber": "Uber", "ola": "Ola",
        // Acronyms
        "api": "API", "json": "JSON", "url": "URL", "html": "HTML", "css": "CSS", "sql": "SQL", "ui": "UI",
        "ux": "UX", "pdf": "PDF", "usb": "USB", "ceo": "CEO", "cto": "CTO", "faq": "FAQ", "otp": "OTP",
        "upi": "UPI", "gst": "GST", "kyc": "KYC", "emi": "EMI", "sdk": "SDK", "http": "HTTP",
        "https": "HTTPS", "csv": "CSV", "llm": "LLM", "mvp": "MVP", "qa": "QA", "hr": "HR", "ai": "AI",
        "cpu": "CPU", "gpu": "GPU", "ram": "RAM", "ssd": "SSD", "vpn": "VPN", "atm": "ATM", "gps": "GPS",
        // Places
        "india": "India", "delhi": "Delhi", "mumbai": "Mumbai", "bengaluru": "Bengaluru",
        "bangalore": "Bangalore", "hyderabad": "Hyderabad", "chennai": "Chennai", "pune": "Pune",
        "kolkata": "Kolkata", "goa": "Goa", "london": "London",
    ]

    /// Also ordinary words: capitalised only next to a clue ("on slack", "zoom link").
    static let brandsNeedingContext: [String: String] = [
        "zoom": "Zoom", "slack": "Slack", "teams": "Teams", "notion": "Notion", "meet": "Meet",
        "excel": "Excel", "signal": "Signal", "claude": "Claude",
    ]
    private static let brandLeaders: Set<String> = ["on", "in", "via", "over", "using", "through", "from"]
    private static let brandFollowers: Set<String> = [
        "link", "call", "meeting", "invite", "room", "chat", "channel", "message", "thread", "workspace",
        "huddle", "doc", "sheet", "page",
    ]

    /// Also ordinary words: capitalised only after a determiner ("the pin", "my id").
    static let acronymsNeedingContext: [String: String] = ["pin": "PIN", "id": "ID"]
    private static let determiners: Set<String> = ["the", "a", "an", "my", "your", "our", "their", "this", "that"]

    /// Common first names. Anything else comes from the user's Dictionary.
    static let names: Set<String> = [
        "aarav", "aditi", "aditya", "akash", "amit", "ananya", "anil", "anita", "anjali", "ankit", "arjun",
        "arun", "ashok", "deepak", "divya", "gaurav", "isha", "karan", "kavya", "kiran", "manish", "meera",
        "neha", "nikhil", "nisha", "pooja", "prakash", "priya", "rahul", "raj", "rajesh", "rakesh", "ravi",
        "riya", "rohan", "rohit", "sachin", "sanjay", "shreya", "sneha", "sunil", "suresh", "tanvi",
        "varun", "vijay", "vikram", "vivek", "alex", "anna", "ben", "chris", "daniel", "david", "emily",
        "emma", "james", "john", "kate", "kevin", "laura", "lisa", "maria", "michael", "mike", "paul",
        "peter", "rachel", "sam", "sarah", "steve", "tom",
    ]

    func apply(_ tokens: inout [Token]) {
        for index in tokens.indices where tokens[index].isWord {
            let core = tokens[index].core
            guard !core.isEmpty, core == core.lowercased(), !Lexicon.isLink(core) else { continue }
            if let proper = properForm(of: core, at: index, in: tokens) {
                tokens[index].core = proper
            }
        }
    }

    private func properForm(of word: String, at index: Int, in tokens: [Token]) -> String? {
        if let proper = Self.always[word] { return proper }
        if Self.names.contains(word) || Lexicon.weekdays.contains(word) { return capitalised(word) }
        // "may" and "march" are also verbs; the date rule capitalises them next to a day.
        if Lexicon.months.contains(word), word != "may", word != "march" { return capitalised(word) }

        let previous = index > 0 && tokens[index - 1].isWord ? tokens[index - 1].lower : nil
        let next = index + 1 < tokens.count && tokens[index + 1].isWord ? tokens[index + 1].lower : nil

        if let brand = Self.brandsNeedingContext[word],
           previous.map(Self.brandLeaders.contains) == true || next.map(Self.brandFollowers.contains) == true {
            return brand
        }
        if let acronym = Self.acronymsNeedingContext[word], previous.map(Self.determiners.contains) == true {
            return acronym
        }
        return nil
    }

    private func capitalised(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }
}
