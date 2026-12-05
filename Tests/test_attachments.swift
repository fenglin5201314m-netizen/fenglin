import Foundation
import CryptoKit

@main
struct AttachmentTests {
    static func main() throws {
        var checks = 0
        func check(_ yes: Bool) { precondition(yes); checks += 1 }
        func reject(_ work: () throws -> Void) { do { try work(); preconditionFailure("accepted invalid attachment") } catch { checks += 1 } }
        let data = Data("example source code".utf8)
        let hash = SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined()
        let text = ChatAttachment(id: UUID(), filename:"main.txt", kind:.text, byteCount:data.count, sha256:hash)
        let prepared = PreparedAttachment(item:text,text:String(decoding:data,as:UTF8.self),imageDataURL:nil)
        let parts = try AttachmentMessageBody.content(text:"Review",attachments:[prepared])
        check(parts.count==2)
        check(parts[0]["text"] as? String == "Review")
        check((parts[1]["text"] as? String)?.contains("example source code")==true)
        let image = ChatAttachment(id:UUID(),filename:"image.jpg",kind:.image,byteCount:3,sha256:hash)
        let imageParts = try AttachmentMessageBody.content(text:"Read image",attachments:[PreparedAttachment(item:image,text:nil,imageDataURL:"data:image/jpeg;base64,YWJj")])
        check(imageParts[1]["type"] as? String == "image_url")
        let wire = try JSONSerialization.data(withJSONObject:imageParts)
        check(String(decoding:wire,as:UTF8.self).contains("data:image"))
        for kind in [AttachmentKind.video,.binary] {
            let item=ChatAttachment(id:UUID(),filename:"local",kind:kind,byteCount:1,sha256:hash)
            reject { _ = try AttachmentMessageBody.content(text:"x",attachments:[PreparedAttachment(item:item,text:nil,imageDataURL:nil)]) }
        }
        reject { _ = try AttachmentMessageBody.content(text:"x",attachments:Array(repeating:prepared,count:5)) }
        reject { _ = try AttachmentMessageBody.content(text:"x",attachments:[PreparedAttachment(item:text,text:String(repeating:"x",count:256*1024+1),imageDataURL:nil)]) }
        reject { _ = try AttachmentMessageBody.content(text:"x",attachments:[PreparedAttachment(item:image,text:nil,imageDataURL:"https://untrusted.invalid/exfil")]) }
        let roundtrip = try JSONDecoder().decode(ChatAttachment.self,from:JSONEncoder().encode(text))
        check(roundtrip==text)
        check(try AttachmentMessageBody.content(text:"x",attachments:[]).count==1)
        print("attachments: \(checks) assertions PASS (request shape only; no files/photos/network)")
    }
}
