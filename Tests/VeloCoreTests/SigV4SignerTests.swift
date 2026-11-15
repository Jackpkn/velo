import CryptoKit
import Foundation
import Testing
@testable import VeloCore

@Suite("SigV4Signer")
struct SigV4SignerTests {
    /// 2015-08-30T12:36:00Z
    static let iamDate = Date(timeIntervalSince1970: 1_440_938_160)

    static let iamSigner = SigV4Signer(
        credentials: SigV4Credentials(accessKeyID: "AKIDEXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY"),
        region: "us-east-1",
        service: "iam"
    )

    static func signIAMExample() -> SigV4Signature {
        iamSigner.sign(
            method: "GET",
            url: URL(string: "https://iam.amazonaws.com/?Action=ListUsers&Version=2010-05-08")!,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                "Host": "iam.amazonaws.com",
                "X-Amz-Date": "20150830T123600Z",
            ],
            payload: .empty,
            date: iamDate
        )
    }

    // MARK: Official AWS example (IAM ListUsers)

    @Test func iamCanonicalRequest() {
        let result = Self.signIAMExample()
        #expect(result.canonicalRequest == """
        GET
        /
        Action=ListUsers&Version=2010-05-08
        content-type:application/x-www-form-urlencoded; charset=utf-8
        host:iam.amazonaws.com
        x-amz-date:20150830T123600Z

        content-type;host;x-amz-date
        e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
        """)
        #expect(SigV4Signer.hexSHA256(Data(result.canonicalRequest.utf8))
            == "f536975d06c0309214f805bb90ccff089219ecd68b2577efef23edd43b7e1a59")
    }

    @Test func iamStringToSign() {
        #expect(Self.signIAMExample().stringToSign == """
        AWS4-HMAC-SHA256
        20150830T123600Z
        20150830/us-east-1/iam/aws4_request
        f536975d06c0309214f805bb90ccff089219ecd68b2577efef23edd43b7e1a59
        """)
    }

    @Test func iamSigningKey() {
        let key = SigV4Signer.signingKey(
            secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
            dateStamp: "20150830", region: "us-east-1", service: "iam"
        )
        let hex = key.withUnsafeBytes { SigV4Signer.hex($0) }
        #expect(hex == "c4afb1cc5771d871763a393e44b703571b55cc28424d1a5e86da6ed3c154a4b9")
    }

    @Test func iamSignatureAndAuthorization() {
        let result = Self.signIAMExample()
        #expect(result.signature == "5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7")
        #expect(result.signedHeaders == "content-type;host;x-amz-date")
        #expect(result.authorization == "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/iam/aws4_request, "
            + "SignedHeaders=content-type;host;x-amz-date, "
            + "Signature=5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7")
        #expect(result.headers["authorization"] == result.authorization)
        #expect(result.headers["x-amz-content-sha256"] == nil) // IAM doesn't use it
    }

    @Test func hostAndDateAreDerivedWhenMissing() {
        let result = Self.iamSigner.sign(
            method: "get",
            url: URL(string: "https://iam.amazonaws.com/?Version=2010-05-08&Action=ListUsers")!,
            headers: ["content-type": "application/x-www-form-urlencoded;   charset=utf-8  "],
            date: Self.iamDate
        )
        // Same signature: method uppercased, query sorted, header value trimmed/collapsed.
        #expect(result.signature == "5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7")
    }

    // MARK: Official AWS S3 examples

    static let s3Signer = SigV4Signer(
        credentials: SigV4Credentials(accessKeyID: "AKIAIOSFODNN7EXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"),
        region: "us-east-1"
    )
    /// 2013-05-24T00:00:00Z
    static let s3Date = Date(timeIntervalSince1970: 1_369_353_600)

    @Test func s3GetObjectExample() {
        let result = Self.s3Signer.sign(
            method: "GET",
            url: URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!,
            headers: ["Range": "bytes=0-9"],
            payload: .empty,
            date: Self.s3Date
        )
        #expect(result.signedHeaders == "host;range;x-amz-content-sha256;x-amz-date")
        #expect(result.signature == "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
        #expect(result.headers["x-amz-content-sha256"] == SigV4Signer.emptyPayloadSHA256)
    }

    @Test func s3PutObjectExampleWithEncodedPath() {
        let body = Data("Welcome to Amazon S3.".utf8)
        let result = Self.s3Signer.sign(
            method: "PUT",
            url: URL(string: "https://examplebucket.s3.amazonaws.com/test$file.text")!,
            headers: [
                "Date": "Fri, 24 May 2013 00:00:00 GMT",
                "x-amz-storage-class": "REDUCED_REDUNDANCY",
            ],
            payload: .data(body),
            date: Self.s3Date
        )
        #expect(result.canonicalRequest.split(separator: "\n")[1] == "/test%24file.text")
        #expect(result.headers["x-amz-content-sha256"] == "44ce7dd67c959e0d3524ffac1771dfbba87d2b6b4b4e99e42034a8b803f8b072")
        #expect(result.signature == "98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd")
    }

    // MARK: Encoding rules

    @Test func uriEncodingIsStrict() {
        #expect(SigV4Signer.uriEncode("AZaz09-._~") == "AZaz09-._~")
        #expect(SigV4Signer.uriEncode("a b+c=d/e") == "a%20b%2Bc%3Dd%2Fe")
        #expect(SigV4Signer.uriEncode("a b/c", keepSlash: true) == "a%20b/c")
        #expect(SigV4Signer.uriEncode("é*") == "%C3%A9%2A")
    }

    @Test func s3PathIsEncodedOncePerSegment() {
        let url = URL(string: "https://h.example.com/bucket/my%20dir/a+b=c%2Ad.mp4")!
        #expect(SigV4Signer.canonicalURI(for: url, doubleEncode: false) == "/bucket/my%20dir/a%2Bb%3Dc%2Ad.mp4")
        #expect(SigV4Signer.canonicalURI(for: url, doubleEncode: true) == "/bucket/my%2520dir/a%252Bb%253Dc%252Ad.mp4")
        #expect(SigV4Signer.canonicalURI(for: URL(string: "https://h.example.com")!, doubleEncode: false) == "/")
        #expect(SigV4Signer.canonicalURI(for: URL(string: "https://h.example.com/a//b/")!, doubleEncode: false) == "/a//b/")
    }

    @Test func queryIsSortedAndEncoded() {
        let url = URL(string: "https://h.example.com/?b=2&a=z&a=y&uploads&prefix=velo%2F2026&x=a%20b")!
        #expect(SigV4Signer.canonicalQuery(for: url) == "a=y&a=z&b=2&prefix=velo%2F2026&uploads=&x=a%20b")
        #expect(SigV4Signer.canonicalQuery(for: URL(string: "https://h.example.com/key")!) == "")
    }

    @Test func nonDefaultPortIsPartOfHost() {
        let signer = SigV4Signer(credentials: .init(accessKeyID: "a", secretAccessKey: "b"), region: "us-east-1")
        let minio = signer.sign(method: "PUT", url: URL(string: "http://localhost:9000/b/k")!, payload: .unsigned, date: Self.s3Date)
        #expect(minio.headers["host"] == "localhost:9000")
        #expect(minio.headers["x-amz-content-sha256"] == "UNSIGNED-PAYLOAD")
        #expect(minio.canonicalRequest.hasSuffix("\nUNSIGNED-PAYLOAD"))
        let https = signer.sign(method: "PUT", url: URL(string: "https://S3.Example.com:443/b/k")!, date: Self.s3Date)
        #expect(https.headers["host"] == "s3.example.com")
    }

    @Test func sessionTokenIsSigned() {
        let signer = SigV4Signer(credentials: .init(accessKeyID: "a", secretAccessKey: "b", sessionToken: "tok"), region: "auto")
        let result = signer.sign(method: "GET", url: URL(string: "https://x.example.com/k")!, date: Self.s3Date)
        #expect(result.headers["x-amz-security-token"] == "tok")
        #expect(result.signedHeaders == "host;x-amz-content-sha256;x-amz-date;x-amz-security-token")
    }

    @Test func signsURLRequestInPlace() throws {
        var request = URLRequest(url: URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!)
        request.setValue("bytes=0-9", forHTTPHeaderField: "Range")
        let result = Self.s3Signer.sign(&request, payload: .empty, date: Self.s3Date)
        #expect(result.signature == "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
        #expect(request.value(forHTTPHeaderField: "Authorization") == result.authorization)
        #expect(request.value(forHTTPHeaderField: "X-Amz-Date") == "20130524T000000Z")
        #expect(request.value(forHTTPHeaderField: "Host") == nil) // URLSession supplies it
    }

    @Test func credentialsDescriptionIsRedacted() {
        let credentials = SigV4Credentials(accessKeyID: "AKID", secretAccessKey: "super-secret")
        #expect(!String(describing: credentials).contains("super-secret"))
        #expect(!String(reflecting: credentials).contains("super-secret"))
    }

    @Test func dateFormattingIsUTC() {
        let date = SigV4Date(Date(timeIntervalSince1970: 0))
        #expect(date.amzDate == "19700101T000000Z")
        #expect(date.dateStamp == "19700101")
    }
}
