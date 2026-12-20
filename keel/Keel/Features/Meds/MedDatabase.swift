import Foundation

/// One medication from the database: a name with the strengths and forms it comes in.
struct MedSuggestion: Identifiable, Hashable {
    var id: String { name.lowercased() }
    /// As the database writes it, e.g. "lisinopril (Oral Pill)" or "Zoloft (sertraline)".
    let name: String
    /// "10 mg Tab", "20 mg Tab", …
    var strengths: [String] = []
    /// RxNorm ids, one per strength, when the database gave them.
    var rxcuis: [String] = []
    var fromDatabase = false

    /// "lisinopril" from "lisinopril (Oral Pill)": the name to store on the medication.
    var plainName: String {
        let base = name.components(separatedBy: " (").first ?? name
        // Brand entries from the built-in list carry the generic in brackets: keep the brand, it's what's on the box.
        return base.trimmingCharacters(in: .whitespaces)
    }
    /// "Oral Pill", "Injectable", … or the generic name for a brand from the built-in list.
    var detail: String? {
        guard let open = name.range(of: " ("), name.hasSuffix(")") else { return nil }
        return String(name[open.upperBound..<name.index(before: name.endIndex)])
    }
}

/// Medication search: the US National Library of Medicine's drug lists (RxTerms for predictions with strengths,
/// RxNorm for close matches to a misspelling or a misread label), with a built-in list of common medicines so
/// predictions start on the first letter and still work offline.
@MainActor
enum MedDatabase {
    private static var cache: [String: [MedSuggestion]] = [:]

    /// The built-in list, matched as you type (start of the name or of any word, brand or generic).
    nonisolated static func local(_ query: String, limit: Int = 8) -> [MedSuggestion] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let starts = common.filter { $0.lowercased().hasPrefix(q) }
        let words = common.filter { n in
            !n.lowercased().hasPrefix(q) && n.lowercased().split(whereSeparator: { !$0.isLetter }).contains { $0.hasPrefix(q) }
        }
        return (starts + words).prefix(limit).map { MedSuggestion(name: $0) }
    }

    /// Predictions as you type: the built-in list at once, then the full database (with strengths) when it answers.
    static func suggest(_ query: String) async -> [MedSuggestion] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return local(q) }
        if let c = cache[q] { return c }
        var comps = URLComponents(string: "https://clinicaltables.nlm.nih.gov/api/rxterms/v3/search")!
        comps.queryItems = [
            URLQueryItem(name: "terms", value: q),
            URLQueryItem(name: "ef", value: "STRENGTHS_AND_FORMS,RXCUIS"),
            URLQueryItem(name: "maxList", value: "12"),
        ]
        guard let url = comps.url else { return local(q) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let found = parseRxTerms(data), !found.isEmpty else {
            return local(q)
        }
        // Database answers first; built-in brand names it didn't list (it lists generics with forms) after.
        let have = Set(found.map { $0.plainName.lowercased() })
        let out = found + local(q, limit: 4).filter { !have.contains($0.plainName.lowercased()) }
        if cache.count > 300 { cache.removeAll() }
        cache[q] = out
        return out
    }

    /// RxTerms answers `[total, [names], {"STRENGTHS_AND_FORMS": [[…]], "RXCUIS": [[…]]}, [[display]]]`.
    nonisolated static func parseRxTerms(_ data: Data) -> [MedSuggestion]? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [Any], arr.count >= 2,
              let names = arr[1] as? [String] else { return nil }
        let extra = arr.count > 2 ? arr[2] as? [String: Any] : nil
        let strengths = extra?["STRENGTHS_AND_FORMS"] as? [[String]] ?? []
        let ids = extra?["RXCUIS"] as? [[String]] ?? []
        return names.enumerated().map { i, n in
            MedSuggestion(name: n,
                          strengths: i < strengths.count ? strengths[i].map { $0.trimmingCharacters(in: .whitespaces) } : [],
                          rxcuis: i < ids.count ? ids[i] : [],
                          fromDatabase: true)
        }
    }

    /// The closest medication to some text (a name read off a label, maybe with a letter or two wrong).
    static func match(_ text: String) async -> MedSuggestion? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 3 else { return nil }
        // 1. The name as read.
        if let exact = await suggest(t).first(where: { sameDrug($0.plainName, t) }) { return exact }
        // 2. RxNorm's spelling-tolerant match, then its strengths from RxTerms.
        if let fixed = await approximate(t), let hit = await suggest(fixed).first { return hit }
        // 3. The built-in list, forgiving a misread letter or two.
        if let near = closestLocal(t) { return (await suggest(near).first) ?? MedSuggestion(name: near) }
        return nil
    }

    /// RxNorm's approximate match: the best-scoring candidate's name.
    private static func approximate(_ term: String) async -> String? {
        var comps = URLComponents(string: "https://rxnav.nlm.nih.gov/REST/approximateTerm.json")!
        comps.queryItems = [URLQueryItem(name: "term", value: term), URLQueryItem(name: "maxEntries", value: "4")]
        guard let url = comps.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let group = obj["approximateGroup"] as? [String: Any],
              let candidates = group["candidate"] as? [[String: Any]] else { return nil }
        let named = candidates.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
        // "lisinopril 10 MG Oral Tablet" → "lisinopril"
        return named.first.map { n in
            let words = n.split(separator: " ")
            let stop = words.firstIndex { $0.first?.isNumber == true } ?? words.endIndex
            return words[..<stop].joined(separator: " ")
        }
    }

    /// Same medicine, ignoring case, form words and a brand's bracketed generic.
    nonisolated static func sameDrug(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            let base = (s.components(separatedBy: " (").first ?? s).lowercased()
            return base.filter { $0.isLetter }
        }
        let ka = key(a), kb = key(b)
        return !ka.isEmpty && (ka == kb || (ka.count >= 5 && kb.hasPrefix(ka)) || (kb.count >= 5 && ka.hasPrefix(kb)))
    }

    /// The built-in name within a couple of letters of the text (OCR reads "l" for "i", drops a letter…).
    nonisolated static func closestLocal(_ text: String) -> String? {
        let t = text.lowercased().filter(\.isLetter)
        guard t.count >= 4 else { return nil }
        var best: (String, Int)?
        for n in common {
            let k = (n.components(separatedBy: " (").first ?? n).lowercased().filter(\.isLetter)
            guard abs(k.count - t.count) <= 2 else { continue }
            let d = distance(k, t)
            if d <= max(1, k.count / 5), d < (best?.1 ?? .max) { best = (n.components(separatedBy: " (").first ?? n, d) }
        }
        return best?.0
    }

    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// Every word in the built-in list, for finding the drug name among the other words on a label.
    nonisolated static let knownWords: Set<String> = {
        var s = Set<String>()
        for n in common {
            for w in n.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count >= 4 { s.insert(String(w)) }
        }
        return s
    }()

    /// Common medicines in the US, UK, Canada and Australia: generics, and brands with their generic in brackets.
    nonisolated static let common: [String] = [
        "acetaminophen", "Tylenol (acetaminophen)", "ibuprofen", "Advil (ibuprofen)", "Motrin (ibuprofen)", "naproxen", "Aleve (naproxen)",
        "aspirin", "paracetamol", "celecoxib", "Celebrex (celecoxib)", "meloxicam", "diclofenac", "tramadol", "oxycodone", "hydrocodone",
        "morphine", "codeine", "gabapentin", "Neurontin (gabapentin)", "pregabalin", "Lyrica (pregabalin)", "cyclobenzaprine", "methocarbamol",
        "baclofen", "tizanidine", "sumatriptan", "Imitrex (sumatriptan)", "rizatriptan", "topiramate", "Topamax (topiramate)",
        "lisinopril", "Zestril (lisinopril)", "Prinivil (lisinopril)", "losartan", "Cozaar (losartan)", "valsartan", "Diovan (valsartan)",
        "olmesartan", "irbesartan", "telmisartan", "amlodipine", "Norvasc (amlodipine)", "nifedipine", "diltiazem", "verapamil",
        "metoprolol", "Lopressor (metoprolol)", "Toprol XL (metoprolol)", "atenolol", "carvedilol", "Coreg (carvedilol)", "propranolol",
        "bisoprolol", "nebivolol", "hydrochlorothiazide", "chlorthalidone", "furosemide", "Lasix (furosemide)", "bumetanide", "torsemide",
        "spironolactone", "triamterene", "enalapril", "ramipril", "benazepril", "quinapril", "clonidine", "hydralazine", "doxazosin",
        "atorvastatin", "Lipitor (atorvastatin)", "rosuvastatin", "Crestor (rosuvastatin)", "simvastatin", "Zocor (simvastatin)",
        "pravastatin", "lovastatin", "ezetimibe", "Zetia (ezetimibe)", "fenofibrate", "gemfibrozil", "icosapent ethyl", "Vascepa (icosapent ethyl)",
        "warfarin", "Coumadin (warfarin)", "apixaban", "Eliquis (apixaban)", "rivaroxaban", "Xarelto (rivaroxaban)", "dabigatran", "clopidogrel",
        "Plavix (clopidogrel)", "ticagrelor", "digoxin", "amiodarone", "isosorbide mononitrate", "nitroglycerin", "ranolazine",
        "metformin", "Glucophage (metformin)", "glipizide", "glimepiride", "glyburide", "pioglitazone", "sitagliptin", "Januvia (sitagliptin)",
        "empagliflozin", "Jardiance (empagliflozin)", "dapagliflozin", "Farxiga (dapagliflozin)", "canagliflozin", "semaglutide",
        "Ozempic (semaglutide)", "Wegovy (semaglutide)", "Rybelsus (semaglutide)", "tirzepatide", "Mounjaro (tirzepatide)", "Zepbound (tirzepatide)",
        "liraglutide", "Victoza (liraglutide)", "dulaglutide", "Trulicity (dulaglutide)", "insulin glargine", "Lantus (insulin glargine)",
        "Basaglar (insulin glargine)", "insulin lispro", "Humalog (insulin lispro)", "insulin aspart", "Novolog (insulin aspart)",
        "insulin detemir", "insulin degludec", "Tresiba (insulin degludec)",
        "levothyroxine", "Synthroid (levothyroxine)", "Levoxyl (levothyroxine)", "liothyronine", "methimazole",
        "sertraline", "Zoloft (sertraline)", "fluoxetine", "Prozac (fluoxetine)", "escitalopram", "Lexapro (escitalopram)", "citalopram",
        "Celexa (citalopram)", "paroxetine", "Paxil (paroxetine)", "fluvoxamine", "venlafaxine", "Effexor (venlafaxine)", "desvenlafaxine",
        "duloxetine", "Cymbalta (duloxetine)", "bupropion", "Wellbutrin (bupropion)", "mirtazapine", "Remeron (mirtazapine)", "trazodone",
        "vortioxetine", "Trintellix (vortioxetine)", "amitriptyline", "nortriptyline", "buspirone", "hydroxyzine", "lamotrigine",
        "Lamictal (lamotrigine)", "lithium", "valproate", "divalproex", "Depakote (divalproex)", "carbamazepine", "oxcarbazepine",
        "levetiracetam", "Keppra (levetiracetam)", "quetiapine", "Seroquel (quetiapine)", "aripiprazole", "Abilify (aripiprazole)",
        "risperidone", "Risperdal (risperidone)", "olanzapine", "Zyprexa (olanzapine)", "lurasidone", "Latuda (lurasidone)", "ziprasidone",
        "clozapine", "haloperidol", "brexpiprazole", "Rexulti (brexpiprazole)", "cariprazine", "Vraylar (cariprazine)",
        "methylphenidate", "Ritalin (methylphenidate)", "Concerta (methylphenidate)", "dexmethylphenidate", "Focalin (dexmethylphenidate)",
        "amphetamine", "Adderall (amphetamine/dextroamphetamine)", "lisdexamfetamine", "Vyvanse (lisdexamfetamine)", "dextroamphetamine",
        "atomoxetine", "Strattera (atomoxetine)", "guanfacine", "Intuniv (guanfacine)", "viloxazine", "Qelbree (viloxazine)", "modafinil",
        "armodafinil", "alprazolam", "Xanax (alprazolam)", "lorazepam", "Ativan (lorazepam)", "clonazepam", "Klonopin (clonazepam)",
        "diazepam", "Valium (diazepam)", "zolpidem", "Ambien (zolpidem)", "eszopiclone", "melatonin", "suvorexant", "doxepin",
        "naltrexone", "buprenorphine", "Suboxone (buprenorphine/naloxone)", "varenicline", "Chantix (varenicline)", "nicotine",
        "omeprazole", "Prilosec (omeprazole)", "esomeprazole", "Nexium (esomeprazole)", "pantoprazole", "Protonix (pantoprazole)",
        "lansoprazole", "famotidine", "Pepcid (famotidine)", "ondansetron", "Zofran (ondansetron)", "metoclopramide", "promethazine",
        "loperamide", "docusate", "polyethylene glycol", "Miralax (polyethylene glycol)", "senna", "bisacodyl", "dicyclomine",
        "mesalamine", "linaclotide", "Linzess (linaclotide)", "ursodiol",
        "albuterol", "Ventolin (albuterol)", "ProAir (albuterol)", "fluticasone", "Flonase (fluticasone)", "Flovent (fluticasone)",
        "budesonide", "Symbicort (budesonide/formoterol)", "Advair (fluticasone/salmeterol)", "Breo (fluticasone/vilanterol)",
        "tiotropium", "Spiriva (tiotropium)", "montelukast", "Singulair (montelukast)", "cetirizine", "Zyrtec (cetirizine)",
        "loratadine", "Claritin (loratadine)", "fexofenadine", "Allegra (fexofenadine)", "levocetirizine", "diphenhydramine",
        "Benadryl (diphenhydramine)", "pseudoephedrine", "guaifenesin", "benzonatate", "dextromethorphan",
        "amoxicillin", "amoxicillin/clavulanate", "Augmentin (amoxicillin/clavulanate)", "azithromycin", "Zithromax (azithromycin)",
        "doxycycline", "cephalexin", "Keflex (cephalexin)", "cefdinir", "ciprofloxacin", "levofloxacin", "sulfamethoxazole/trimethoprim",
        "Bactrim (sulfamethoxazole/trimethoprim)", "nitrofurantoin", "Macrobid (nitrofurantoin)", "clindamycin", "metronidazole",
        "penicillin", "minocycline", "valacyclovir", "Valtrex (valacyclovir)", "acyclovir", "oseltamivir", "Tamiflu (oseltamivir)",
        "fluconazole", "Diflucan (fluconazole)", "terbinafine", "nystatin", "hydroxychloroquine", "Plaquenil (hydroxychloroquine)",
        "prednisone", "prednisolone", "methylprednisolone", "Medrol (methylprednisolone)", "dexamethasone", "hydrocortisone",
        "triamcinolone", "allopurinol", "colchicine", "febuxostat", "methotrexate", "adalimumab", "Humira (adalimumab)", "etanercept",
        "Enbrel (etanercept)", "dupilumab", "Dupixent (dupilumab)",
        "alendronate", "Fosamax (alendronate)", "estradiol", "progesterone", "medroxyprogesterone", "norethindrone",
        "levonorgestrel", "ethinyl estradiol/norgestimate", "drospirenone/ethinyl estradiol", "Yaz (drospirenone/ethinyl estradiol)",
        "testosterone", "finasteride", "Propecia (finasteride)", "tamsulosin", "Flomax (tamsulosin)", "dutasteride", "oxybutynin",
        "mirabegron", "Myrbetriq (mirabegron)", "tolterodine", "sildenafil", "Viagra (sildenafil)", "tadalafil", "Cialis (tadalafil)",
        "spironolactone", "tretinoin", "isotretinoin", "minoxidil",
        "latanoprost", "timolol", "brimonidine", "cyclosporine", "Restasis (cyclosporine)",
        "donepezil", "Aricept (donepezil)", "memantine", "Namenda (memantine)", "carbidopa/levodopa", "Sinemet (carbidopa/levodopa)",
        "pramipexole", "ropinirole",
        "folic acid", "vitamin D3", "cholecalciferol", "ergocalciferol", "vitamin B12", "cyanocobalamin", "ferrous sulfate", "iron",
        "potassium chloride", "magnesium oxide", "calcium carbonate", "prenatal vitamins", "fish oil", "multivitamin",
        "epinephrine", "EpiPen (epinephrine)", "naloxone", "Narcan (naloxone)",
    ]
}
