import Foundation

/// Check source values separately from the model's arithmetic. Never attest the result.
enum Derivation {
    static let label="（模型推算，未核算）"
    static let instructions="""
    需要计算或单位换算时，按「原文输入值及单位 ⇒ 带输入值的算式 = 结果 [编号]」同一行输出，引用放行末。原文输入须有直接证据。换算系数可根据题设使用。不得将推算当作原文报告值。无需计算时不用此格式。
    """

    private static func sharesInput(_ lhs:Set<String>,inputs:String,percentagePoints:Bool)->Bool {
        let values=ClaimCheck.numbers(ClaimCheck.normalized(inputs))
        if !lhs.isDisjoint(with:values) {return true}
        return percentagePoints && lhs.contains { $0.hasSuffix("%") && values.contains(String($0.dropLast())) }
    }

    static func prepare(_ raw:String,question:String,links:[SourceLink]=[])->String {
        var parts=raw.components(separatedBy:"<<<")
        let requested=question.range(of:#"换算|折合|换成|约合|转为|百分|分数|几分|几个|多少个|百分点|比例|比值|比为|提高|降低|增加|下降|几倍|多少倍|推算|计算|相差|增量|用.*表示|多少|convert|percent|ratio|calculate"#,options:[.regularExpression,.caseInsensitive]) != nil
        parts[0]=parts[0].replacingOccurrences(of:label,with:"").components(separatedBy:.newlines).map { line in
            let pair=line.components(separatedBy:"⇒")
            guard requested,pair.count==2 else {return line}
            let rhs=pair[1].replacingOccurrences(of:#"\[\d+\]"#,with:"",options:.regularExpression)
            let lhs=ClaimCheck.numbers(ClaimCheck.normalized(pair[0]))
            let inputs=rhs.components(separatedBy:CharacterSet(charactersIn:"=≈＝")).first ?? ""
            guard rhs.count<=180,inputs != rhs,
                  !ClaimCheck.numbers(ClaimCheck.normalized(String(rhs.dropFirst(inputs.count)))).isEmpty
            else {return line}
            // A constant provided by the question is not a reported measurement.
            let given=ClaimCheck.numbers(ClaimCheck.normalized(question))
            let operands=ClaimCheck.numbers(ClaimCheck.normalized(inputs))
            let shared=sharesInput(lhs,inputs:inputs,percentagePoints:rhs.contains("百分点"))
            let cited=line.matches(of:#/\[(\d+)\]/#).compactMap { m -> String? in
                guard let id=Int(m.1),links.indices.contains(id-1) else {return nil}
                return links[id-1].excerpt
            }.joined(separator:" ")
            if !cited.isEmpty {
                let source=ClaimCheck.numbers(ClaimCheck.normalized(cited))
                if !operands.isDisjoint(with:source),operands.isSubset(of:source.union(given)),
                   lhs.subtracting(source).isSubset(of:given),
                   !lhs.isDisjoint(with:given), !lhs.isSubset(of:source) {
                    return "依据原文和题设"+label+pair[0]+" ⇒ "+pair[1]
                }
                if lhs.isEmpty,operands.count>=2,operands.isSubset(of:source) {
                    return pair[0]+label+pair[1]
                }
            }
            guard shared else {return line}
            return pair[0]+label+pair[1]
        }.joined(separator:"\n")
        return parts.joined(separator:"<<<")
    }
}
