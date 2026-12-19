import Foundation

enum FactValidation {
    private static let locale=Locale(identifier:"en_US_POSIX")

    // Extend proof only with dimensioned equivalents. Never treat a bare scalar
    // as evidence for the converted value in a different quantity.
    static func equivalentProof(_ claim:String,_ proof:String)->String {
        var result=proof.replacingOccurrences(of:#"(?<![\d.])—(?=\d)"#,with:"-",options:.regularExpression)
        let scales:[String:(String,Decimal)]=[
            "second":("秒",1),"seconds":("秒",1),"s":("秒",1),"ms":("秒",0.001),
            "minute":("秒",60),"minutes":("秒",60),"min":("秒",60),
            "km":("米",1000),"m":("米",1),"cm":("米",0.01),"mm":("米",0.001)
        ]
        for m in proof.matches(of:#/(?:^|[^\w.+-])([+-]?\d+(?:\.\d+)?)\s*(minutes?|seconds?|min|ms|s|km|cm|mm|m|billion|million|thousand)\b(?!\s*[/²³^])/#) {
            guard let number=Decimal(string:String(m.1),locale:locale) else {continue}
            let unit=String(m.2)
            if let (target,scale)=scales[unit] {
                let value="\(number*scale)"
                if claim.matches(of:#/([+-]?\d+(?:\.\d+)?)\s*([秒米])(?!每|\/|²|³)/#).contains(where:{
                    String($0.2)==target && Decimal(string:String($0.1),locale:locale)==number*scale
                }) {result+=" "+value}
            } else {
                let scale:Decimal=unit=="billion" ? 1_000_000_000 : unit=="million" ? 1_000_000 : 1000
                result+=" \(number*scale)"
            }
        }
        return result
    }

    // Treat an identifier as a name only when matching numeric evidence failed.
    // Keep the warning visible if the identifier itself is absent in the excerpt.
    static let caution="（标识或符号待核对）"
    static func assess(_ claim:String,evidence:String)->([String],Bool) {
        let proof=equivalentProof(claim,evidence)
        let issues=ClaimCheck.issues(claim,proof)
        guard !issues.isEmpty else {return ([],false)}
        let reduced=claim.replacingOccurrences(of:#"(?<![A-Za-z0-9])[A-Z][A-Z0-9]{1,18}-\d+[a-z]?(?![A-Za-z0-9.])"#,with:"",options:.regularExpression)
        if reduced != claim && ClaimCheck.issues(reduced,proof).isEmpty {return ([],true)}
        if ClaimCheck.numbers(ClaimCheck.normalized(claim)).isEmpty,
           claim.range(of:#"（[A-Za-z]{2,} [A-Za-z ]{2,}）"#,options:.regularExpression) != nil,
           ClaimCheck.issues(claim.replacingOccurrences(of:#"（[A-Za-z ]+）"#,with:"",options:.regularExpression),proof).isEmpty {
            return ([],true)
        }
        return (issues,false)
    }

    // Only exact, single-operation equalities with ordinary decimal operands.
    // Rounded, compound or unit-bearing formulas remain explicitly unverified.
    static func wrongEquality(_ text:String)->Bool {
        let math=text.components(separatedBy:Derivation.label).last ?? text
        let expression=math.components(separatedBy:"⇒").last ?? math
        guard let m=expression.firstMatch(of:#/^\s*([+-]?\d{1,12}(?:\.\d{1,6})?)\s*([+−×÷*/-])\s*([+-]?\d{1,12}(?:\.\d{1,6})?)\s*[=＝]\s*([+-]?\d{1,12}(?:\.\d{1,6})?)\s*(?:秒|米|个|次)?[。.]?\s*$/#),
              let a=Decimal(string:String(m.1),locale:locale),
              let b=Decimal(string:String(m.3),locale:locale),
              let c=Decimal(string:String(m.4),locale:locale) else {return false}
        switch m.2 {
        case "+":return a+b != c
        case "-","−":return a-b != c
        case "×","*":return a*b != c
        default:return b==0 || a != b*c
        }
    }
}

extension ChatEngine {
    // Retain a self-contained leading fact with its trailing citation block.
    // Never transfer an inline citation to a different clause.
    static func independentFact(_ line:String,links:[SourceLink])->String? {
        let text=citations(line)
        guard !text.contains("⟦"),!text.contains("⇒"),!text.contains(Derivation.label),
              let tail=text.firstMatch(of:#/((?:\[\d+\]\s*)+)[。.]?\s*$/#) else {return nil}
        let body=String(text[..<tail.range.lowerBound])
        guard !body.contains("["),let split=body.range(of:#"[，；。]"#,options:.regularExpression) else {return nil}
        var fact=String(body[..<split.lowerBound])
        if (fact.hasSuffix("时") || fact.hasSuffix("中") || fact.hasSuffix("下")),body[split.lowerBound]=="，",
           let next=body[split.upperBound...].firstIndex(of:"，") {
            fact=String(body[..<next])
        }
        guard fact.count>=5,!fact.hasSuffix("时"),!["如果","假如","假设","若","当","虽然","除非","仅当"].contains(where:fact.hasPrefix),
              fact.range(of:#"未报告|未公布|未涉及|未提供|未提及|未给出|(?:为|是|达到|等于|[=＝])[^，；]*[0-9]"#,options:.regularExpression) != nil else {return nil}
        let piece=fact+" "+String(tail.1)
        let check=verify(piece,links:links)
        return check.2.isEmpty && !check.1.isEmpty ? check.0:nil
    }

    // An OCR-damaged exponent can occur inside a condition or a compound unit.
    // Hide that quantity, not the condition. Recheck the entire remaining claim.
    static func maskedQuantity(_ line:String,links:[SourceLink])->String? {
        guard !line.contains("⇒"),!line.contains(Derivation.label),!line.contains("⟦") else {return nil}
        let pattern = #/(?:(?:[+−-]?\d+(?:\.\d+)?)\s*[×⨯]\s*)?10(?:[⁺⁻]?[⁰¹²³⁴⁵⁶⁷⁸⁹]+|\^\{?[+-]?\d+\}?)/#
        let matches=line.matches(of:pattern)
        guard matches.count==1,let m=matches.first else {return nil}
        var masked=line
        masked.replaceSubrange(m.range,with:"〔数值待核对〕")
        let body=masked.replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression)
        guard body.range(of:#"(?:为|是|达到|等于|[=＝])\s*[-−+]?\d"#,options:.regularExpression) != nil else {return nil}
        let check=verify(masked,links:links)
        return check.2.isEmpty && !check.1.isEmpty ? check.0:nil
    }
}
