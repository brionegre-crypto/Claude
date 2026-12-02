import Foundation

/// Next-word guesses from the first day, before Keel has learned your writing: the most common English follow-ups
/// for the most common words (what Apple's keyboard offers out of the box). Your own word pairs always come first,
/// and Apple Intelligence fills in after a pause when neither knows.
enum StarterWords {
    static func after(_ word: String) -> [String] { table[word.lowercased()] ?? [] }

    private static let table: [String: [String]] = [
        "i": ["am", "have", "will"], "i'm": ["going", "not", "so"], "i've": ["been", "got", "never"], "i'll": ["be", "send", "call"],
        "i'd": ["love", "like", "be"], "you": ["are", "can", "know"], "you're": ["welcome", "right", "the"], "we": ["are", "can", "have"],
        "we're": ["going", "on", "all"], "they": ["are", "were", "have"], "he": ["is", "was", "said"], "she": ["is", "was", "said"],
        "it": ["is", "was", "will"], "it's": ["a", "not", "the"], "that": ["is", "was", "you"], "that's": ["a", "great", "what"],
        "this": ["is", "week", "morning"], "there": ["is", "are", "was"], "what": ["is", "time", "do"], "what's": ["up", "the", "going"],
        "how": ["are", "about", "is"], "when": ["you", "is", "are"], "where": ["are", "is", "do"], "why": ["not", "is", "do"],
        "who": ["is", "was", "are"], "can": ["you", "I", "we"], "could": ["you", "be", "we"], "would": ["you", "be", "like"],
        "will": ["be", "you", "do"], "should": ["be", "I", "we"], "do": ["you", "not", "it"], "don't": ["know", "worry", "have"],
        "did": ["you", "not", "it"], "didn't": ["know", "get", "have"], "can't": ["wait", "believe", "do"], "is": ["the", "it", "a"],
        "are": ["you", "we", "the"], "was": ["a", "the", "just"], "have": ["a", "to", "you"], "has": ["been", "a", "to"],
        "had": ["a", "to", "been"], "be": ["a", "there", "able"], "been": ["a", "working", "thinking"], "am": ["going", "not", "so"],
        "the": ["best", "same", "first"], "a": ["good", "great", "few"], "an": ["hour", "email", "update"], "and": ["I", "the", "then"],
        "but": ["I", "the", "it's"], "or": ["not", "the", "a"], "so": ["much", "I", "we"], "if": ["you", "I", "it"],
        "of": ["the", "course", "my"], "in": ["the", "a", "my"], "on": ["the", "my", "it"], "at": ["the", "home", "work"],
        "to": ["the", "be", "do"], "for": ["the", "you", "a"], "with": ["the", "you", "my"], "from": ["the", "my", "work"],
        "about": ["it", "the", "that"], "my": ["way", "friend", "phone"], "your": ["help", "email", "time"], "our": ["meeting", "team", "call"],
        "thank": ["you", "God", "goodness"], "thanks": ["for", "so", "again"], "see": ["you", "the", "what"], "let": ["me", "us", "know"],
        "let's": ["go", "do", "talk"], "going": ["to", "on", "out"], "want": ["to", "it", "a"], "need": ["to", "a", "help"],
        "got": ["it", "a", "to"], "get": ["the", "a", "it"], "know": ["what", "if", "how"],
        "think": ["about", "it", "so"], "feel": ["like", "free", "better"], "love": ["you", "it", "that"], "good": ["morning", "night", "luck"],
        "great": ["job", "to", "day"], "happy": ["birthday", "to", "new"], "talk": ["to", "soon", "later"],
        "call": ["me", "you", "back"], "send": ["me", "you", "it"], "please": ["let", "send", "see"], "just": ["a", "wanted", "got"],
        "very": ["much", "good", "well"], "really": ["good", "appreciate", "want"], "all": ["the", "of", "day"], "one": ["of", "more", "thing"],
        "some": ["of", "time", "more"], "no": ["problem", "worries", "one"], "not": ["sure", "a", "the"], "yes": ["I", "please", "sir"],
        "ok": ["I", "thanks", "sounds"], "okay": ["I", "thanks", "sounds"], "sounds": ["good", "great", "like"], "looking": ["forward", "for", "at"],
        "forward": ["to", "this", "the"], "next": ["week", "time", "steps"], "last": ["night", "week", "time"],
        "tomorrow": ["morning", "at", "is"], "today": ["is", "and", "at"], "tonight": ["at", "is", "I"], "right": ["now", "away", "there"],
        "hope": ["you", "your", "all"], "pray": ["for", "that", "you"], "praying": ["for", "that", "with"], "god": ["bless", "is", "will"],
        "meeting": ["at", "today", "with"], "make": ["sure", "it", "a"], "take": ["care", "a", "the"],
        "come": ["to", "over", "back"], "go": ["to", "ahead", "back"], "back": ["to", "home", "in"], "time": ["to", "for", "I"],
        "how's": ["it", "your", "the"], "miss": ["you", "it", "the"], "sorry": ["I", "for", "to"], "welcome": ["to", "back", "home"],
    ]
}
