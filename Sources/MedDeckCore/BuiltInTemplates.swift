import Foundation

enum BuiltInTemplates {
    /// Applied under every card, before the note type's own CSS.
    static let baseCSS = """
    html { -webkit-text-size-adjust: 100%; }
    body { font-family: -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif; font-size: 20px; line-height: 1.45;
           margin: 0; padding: 28px 36px 60px; color: #1d1d1f; background: transparent; }
    body.nightMode { color: #f2f2f7; }
    #qa { max-width: 820px; margin: 0 auto; }
    img { max-width: 100%; height: auto; }
    .cloze { font-weight: 600; color: #0a6cff; }
    .nightMode .cloze { color: #5eb0ff; }
    hr#answer { border: none; border-top: 1px solid rgba(127,127,127,.3); margin: 20px 0; }
    a.hint { color: #0a6cff; font-size: 0.85em; }
    .io-wrap { position: relative; display: inline-block; max-width: 100%; }
    .io-wrap img { display: block; }
    .io-mask { position: absolute; border-radius: 4px; display: flex; align-items: center; justify-content: center;
               font-weight: 700; font-size: 15px; box-sizing: border-box; }
    .io-other { background: #c7c9d1; border: 1px solid #9a9ca6; }
    .io-target { background: #ff8a4c; border: 2px solid #d9581b; color: white; }
    .io-revealed { background: transparent; border: 2px solid #34c759; color: #1f8a3b; }
    .io-revealed span { background: rgba(255,255,255,.85); padding: 0 4px; border-radius: 3px; }
    .io-header { font-weight: 600; margin-bottom: 12px; }
    .source { margin-top: 18px; font-size: 13px; color: #8e8e93; }
    """

    static let css = """
    .card { text-align: center; }
    .extra { margin-top: 14px; font-size: 0.85em; color: #555; text-align: left; }
    .nightMode .extra { color: #c7c7cc; }
    """

    static let basicFront = "{{Front}}"
    static let basicBack = """
    {{FrontSide}}<hr id=answer>{{Back}}{{#Extra}}<div class="extra">{{Extra}}</div>{{/Extra}}{{#Source}}<div class="source">{{Source}}</div>{{/Source}}
    """
    static let clozeFront = "{{cloze:Text}}"
    static let clozeBack = """
    {{cloze:Text}}{{#Extra}}<hr id=answer><div class="extra">{{Extra}}</div>{{/Extra}}{{#Source}}<div class="source">{{Source}}</div>{{/Source}}
    """
}
