import Foundation

/// Gives a step timer a short name ("Simmer red lentils"), so several running timers can be told apart.
/// The name is in the recipe's language, which is read off the action word itself: recipes are never translated
/// and need not match the system language. Word tables, because NaturalLanguage has no Danish.
public enum TimerNamer {
    /// `text` is the step text `match` came from; `foods` are singular and plural names, the step's own first.
    /// nil when there is no good name, so the caller can fall back to the step number.
    public static func name(for match: StepTimerParser.Match, in text: String, heading: String?, foods: [String]) -> String? {
        let sentences = sentences(of: text)
        guard let index = sentences.lastIndex(where: { $0.lowerBound <= match.range.lowerBound }) else { return nil }
        let words = words(in: sentences[index], of: text)
        let actions = words.indices.compactMap { i in action(at: i, in: words).map { (index: i, word: words[i], action: $0) } }
        let before = actions.filter { $0.word.range.upperBound <= match.range.lowerBound }
        // "Cook, stirring, for 5 minutes" is cooking: "stirring" only counts when there is nothing else.
        let found = before.last { $0.word.text != "stirring" } ?? before.last
            ?? actions.first { $0.word.range.lowerBound >= match.range.upperBound }
        guard let found else {
            let title = heading?.trimmingCharacters(in: CharacterSet(charactersIn: "*_#: \n\t")) ?? ""
            return title.isEmpty || title.count > 30 ? nil : title
        }
        let template = found.action
        let mentioned = mentions(of: foods, in: words)
        // "Add the salt and simmer the sauce": what follows the action is what it is done to.
        let object = mentioned.filter { (1...3).contains($0.order.position - found.index) }
        var food = (object.isEmpty ? mentioned.filter { !isMinor($0.name) } : object).min { $0.order < $1.order }?.name
        if food == nil, index > 0 {
            food = mentions(of: foods, in: self.words(in: sentences[index - 1], of: text)).filter { !isMinor($0.name) }
                .min { ($1.order.position, $0.order.rank) < ($0.order.position, $1.order.rank) }?.name
        }
        let plain = template.replacingOccurrences(of: " %", with: "")
        guard let food else { return plain }
        let shown = food.dropFirst().contains(where: \.isUppercase) ? food : food.lowercased()
        let full = template.replacingOccurrences(of: "%", with: shown)
        return full.count > 30 ? plain : full
    }

    // MARK: Text

    private struct Word {
        var text: String
        var range: Range<String.Index>
    }

    private static let boundary = try? NSRegularExpression(pattern: #"[.!?](?=[*_"')\]]*(?:\s|$))|\n"#)
    private static let wordPattern = try? NSRegularExpression(pattern: #"\p{L}+(?:['’-]\p{L}+)*"#)

    private static func sentences(of text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = [], start = text.startIndex
        for m in boundary?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let range = Range(m.range, in: text) else { continue }
            // "15 min. ved 200°" goes on: an abbreviation, not the end of a sentence.
            if text[range] != "\n", text[range.upperBound...].first(where: \.isLetter)?.isLowercase == true,
               !text[range.upperBound...].prefix(while: { !$0.isLetter }).contains("\n") { continue }
            result.append(start..<range.upperBound)
            start = range.upperBound
        }
        result.append(start..<text.endIndex)
        return result
    }

    private static func words(in sentence: Range<String.Index>, of text: String) -> [Word] {
        (wordPattern?.matches(in: text, range: NSRange(sentence, in: text)) ?? []).compactMap { m in
            Range(m.range, in: text).map { Word(text: text[$0].lowercased(), range: $0) }
        }
    }

    // MARK: Actions

    /// Word forms and the name they give; "%" is where the food goes.
    private static let actions: [String: String] = {
        let table = """
        Simmer %: simmer simmers simmering simmered; Boil %: boil boils boiling boiled; Bake %: bake bakes baking baked
        Roast %: roast roasts roasting roasted; Fry %: fry fries frying fried stir-fry; Sauté %: sauté sautés sautéing sautéed saute sauteing
        Sear %: sear sears searing seared; Brown %: brown browns browning browned; Toast %: toast toasts toasting toasted
        Grill %: grill grills grilling grilled grille griller grilles; Steam %: steam steams steaming steamed
        Poach %: poach poaches poaching poached; Cook %: cook cooks cooking cooked; Stir %: stir stirs stirring
        Knead %: knead kneads kneading; Whisk %: whisk whisks whisking; Beat %: beat beats beating; Blend %: blend blends blending blende blender blendes
        Soak %: soak soaks soaking; Marinate %: marinate marinates marinating marinated; Chill %: chill chills chilling
        Refrigerate %: refrigerate refrigerates refrigerating refrigerated; Freeze %: freeze freezes freezing
        Cool %: cool cools cooling; Reduce %: reduce reduces reducing; Melt %: melt melts melting; Heat %: heat heats heating
        Preheat %: preheat preheats preheating; Braise %: braise braises braising braised; Microwave %: microwave microwaves microwaving
        Proof %: proof proofs proofing; Blanch %: blanch blanches blanching
        Rest %: rest rests resting stand stands standing sit sits sitting; Let % rise: rise rises rising
        Simr %: simr simre simrer simres; Kog %: kog koge koger koges; Bag %: bag bage bager bages
        Steg %: steg stege steger steges; Brun %: brun brune bruner brunes; Svits %: svits svitse svitser svitses
        Sauter %: sauter sautere sauterer sauteres; Rist %: rist riste rister ristes; Damp %: damp dampe damper dampes
        Rør %: rør røre rører røres; Ælt %: ælt ælte ælter æltes; Pisk %: pisk piske pisker piskes
        Mariner %: mariner marinere marinerer marineres; Køl %: køl køle køler køles afkøl afkøle afkøler afkøles
        Frys %: frys fryse fryser fryses; Varm %: varm varme varmer varmes; Opvarm %: opvarm opvarme opvarmer opvarmes
        Forvarm %: forvarm forvarme forvarmer forvarmes; Smelt %: smelt smelte smelter smeltes
        Braiser %: braiser braisere braiserer braiseres; Udblød %: udblød udbløde udbløder udblødes
        Blancher %: blancher blanchere blancherer blancheres; Pocher %: pocher pochere pocherer pocheres
        Tilbered %: tilbered tilberede tilbereder tilberedes
        Lad % hvile: hvil hvile hviler; Lad % stå: stå står; Lad % trække: trække trækker; Lad % hæve: hæv hæve hæver hæves
        """
        var result: [String: String] = [:]
        for entry in table.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
            let parts = entry.split(separator: ":")
            for form in parts[1].split(separator: " ") { result[String(form)] = parts[0].trimmingCharacters(in: .whitespaces) }
        }
        return result
    }()

    /// Words before which an action word is really a noun or adjective: "the rest", "a roast", "en rist".
    private static let determiners: Set = ["the", "a", "an", "of", "en", "et"]

    private static func action(at i: Int, in words: [Word]) -> String? {
        let word = words[i].text
        let previous = i > 0 ? words[i - 1].text : "", next = i + 1 < words.count ? words[i + 1].text : ""
        if word == "i", next == "blød" { return "Læg % i blød" }
        if ["køl", "køle", "køler"].contains(word), next == "af" { return "Lad % køle af" }
        guard let template = actions[word] else { return nil }
        if determiners.contains(previous), !["boil", "simmer", "rise"].contains(word) { return nil }
        let isNoun = switch word {
        case "heat": ["medium", "low", "high", "medium-high", "medium-low", "gentle", "moderate", "over", "on", "off", "from"].contains(previous)
        case "reduce", "reducing": ["heat", "temperature"].contains(next) || next == "the" && i + 2 < words.count && ["heat", "temperature"].contains(words[i + 2].text)
        case "brown": ["sugar", "rice", "lentils", "flour", "bread", "sauce", "miso"].contains(next) || ["golden", "dark", "light", "deep"].contains(previous)
        case "brun", "brune": ["farin", "farince", "sukker", "ris", "linser", "bønner"].contains(next)
        case "stand": next == "mixer"
        case "bag": ["ved", "efter", "om"].contains(next) || ["om", "freezer", "plastic", "zip-top", "piping", "roasting"].contains(previous)
        case "steg": ["din", "sin", "til", "den"].contains(previous)
        case "står": ["der", "som"].contains(previous)
        case "varme": ["lav", "middel", "høj", "svag", "jævn", "god", "ved", "for", "på", "af", "fra", "over"].contains(previous)
        case "rist", "grill": previous == "på"
        default: ["sheet", "tray", "tin", "paper", "parchment", "powder", "soda", "pan", "dish"].contains(next)
        }
        return isNoun ? nil : template
    }

    // MARK: Foods

    /// Things made along the way that no ingredient list mentions.
    private static let made = ["dough", "sauce", "bread", "buns", "cake", "soup", "meat", "dej", "sovs", "brød", "bolle", "boller", "kage", "suppe", "kød"]

    /// Seasoning, fat and water: mentioned everywhere, seldom what the timer is for.
    private static let minor: Set = ["salt", "pepper", "water", "oil", "butter", "sugar", "peber", "vand", "olie", "smør", "sukker"]

    private static func isMinor(_ food: String) -> Bool {
        guard let last = food.lowercased().split(whereSeparator: \.isWhitespace).last else { return true }
        return minor.contains(String(last)) || last.hasSuffix("olie")
    }

    /// `order` sorts the best mention first: earliest, whole name before last word only, longest, then list order.
    private static func mentions(of foods: [String], in words: [Word]) -> [(name: String, order: (position: Int, rank: Int))] {
        var result: [(name: String, order: (position: Int, rank: Int))] = []
        for (listed, name) in (foods + made).enumerated() {
            let parts = name.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            guard let last = parts.last else { continue }
            func add(_ position: Int, partial: Bool) {
                result.append((name, (position, (partial ? 1_000_000 : 0) - name.count * 1000 + listed)))
            }
            for i in words.indices {
                if i + parts.count <= words.count, zip(parts.dropLast(), words[i...]).allSatisfy({ $0 == $1.text }),
                   isForm(words[i + parts.count - 1].text, of: last) {
                    add(i, partial: false)
                } else if parts.count > 1, isForm(words[i].text, of: last) {
                    add(i, partial: true)
                }
            }
        }
        return result
    }

    /// Danish definite and plural endings, English plurals. The short ones only follow an "e", or "ris" would match "rist".
    private static func isForm(_ word: String, of food: String) -> Bool {
        guard word.hasPrefix(food) else { return false }
        let ending = String(word.dropFirst(food.count))
        return ["", "s", "es", "e", "en", "et", "er", "ene", "erne"].contains(ending)
            || food.hasSuffix("e") && ["n", "t", "r", "rne"].contains(ending)
            || food.hasSuffix("er") && ending == "ne"
    }
}
