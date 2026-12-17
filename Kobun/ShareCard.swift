import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 訳文を札(画像)にして、他のアプリへ遣る。Android版 ShareCard.kt の移植。
enum ShareCard {

    static func render(input: String, output: String, styleLabel: String) -> UIImage {
        let width: CGFloat = 1080
        let margin: CGFloat = 96
        let textWidth = width - margin * 2

        let titleFont = UIFont.boldSystemFont(ofSize: 54)
        let subFont = UIFont.systemFont(ofSize: 36)
        let bodyFont = UIFont.systemFont(ofSize: 64)
        let inputFont = UIFont.systemFont(ofSize: 40)

        let outputLines = wrap(output, font: bodyFont, maxWidth: textWidth)
        let inputLines = Array(wrap(input, font: inputFont, maxWidth: textWidth).prefix(4))
        let height = max(
            720,
            margin * 2 + 90 + 70 + CGFloat(outputLines.count) * 92
                + 60 + CGFloat(inputLines.count) * 56 + 90)

        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            UIColor.white.setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let dark = UIColor(red: 0x21 / 255, green: 0x21 / 255, blue: 0x21 / 255, alpha: 1)
            let gray = UIColor(red: 0x61 / 255, green: 0x61 / 255, blue: 0x61 / 255, alpha: 1)
            let rule = UIColor(red: 0xBD / 255, green: 0xBD / 255, blue: 0xBD / 255, alpha: 1)

            func draw(_ text: String, font: UIFont, color: UIColor, y: CGFloat) {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: color,
                ]
                (text as NSString).draw(
                    at: CGPoint(x: margin, y: y - font.pointSize), withAttributes: attrs)
            }
            func drawRule(y: CGFloat, lineWidth: CGFloat) {
                rule.setStroke()
                cg.setLineWidth(lineWidth)
                cg.move(to: CGPoint(x: margin, y: y))
                cg.addLine(to: CGPoint(x: width - margin, y: y))
                cg.strokePath()
            }

            var y = margin + 54
            draw("古文翻訳機", font: titleFont, color: dark, y: y)
            y += 64
            draw(styleLabel, font: subFont, color: gray, y: y)
            y += 36
            drawRule(y: y, lineWidth: 6)
            y += 96
            for line in outputLines {
                draw(line, font: bodyFont, color: dark, y: y)
                y += 92
            }
            y += 24
            drawRule(y: y, lineWidth: 3)
            y += 72
            for line in inputLines {
                draw(line, font: inputFont, color: gray, y: y)
                y += 56
            }
        }
    }

    private static func wrap(_ text: String, font: UIFont, maxWidth: CGFloat) -> [String] {
        var lines: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            if paragraph.isEmpty {
                lines.append("")
                continue
            }
            var rest = paragraph
            while !rest.isEmpty {
                var count = 0
                var width: CGFloat = 0
                for character in rest {
                    let w = (String(character) as NSString)
                        .size(withAttributes: [.font: font]).width
                    if width + w > maxWidth && count > 0 { break }
                    width += w
                    count += 1
                }
                if count <= 0 { break }
                lines.append(String(rest.prefix(count)))
                rest = String(rest.dropFirst(count))
            }
        }
        return lines.isEmpty ? [""] : lines
    }
}

/// ShareLink で画像を渡すための転送用ラッパー。
struct ShareCardImage: Transferable {
    let input: String
    let output: String
    let styleLabel: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            ShareCard.render(
                input: item.input, output: item.output, styleLabel: item.styleLabel
            ).pngData() ?? Data()
        }
    }
}
