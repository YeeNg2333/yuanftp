import Foundation
import Testing
@testable import YuanFTPCore

struct DetectionTests {
    @Test func encodingDetectionUTF8() {
        let sample = "计算机网络_第4章_TCP拥塞控制.pptx".data(using: .utf8)!
        let res = EncodingDetector.detect(bytes: sample, serverClaimsUTF8: false)
        #expect(res.encoding == .utf8)
        #expect(!res.isTentativeASCII)
        #expect(EncodingDetector.decode(sample, using: res.encoding) == "计算机网络_第4章_TCP拥塞控制.pptx")
    }

    @Test func encodingDetectionGB18030OverridesFalseUTF8Claim() {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let sample = "系统架构文档_部署手册.pdf\r\n数据库安全运维规范.docx".data(using: gbkEnc)!
        let res = EncodingDetector.detect(bytes: sample, serverClaimsUTF8: true)
        #expect(res.encoding == .gb18030)
        #expect(!res.isTentativeASCII)
        #expect(EncodingDetector.decode(sample, using: res.encoding) == "系统架构文档_部署手册.pdf\r\n数据库安全运维规范.docx")
    }

    @Test func encodingDetectionBig5AndShiftJIS() {
        let big5Data = "系統程式講義_臺灣大學.pdf".data(using: RemoteEncodingOption.big5.stringEncoding)!
        let big5Res = EncodingDetector.detect(bytes: big5Data)
        #expect(big5Res.encoding == .big5 || big5Res.encoding == .gb18030)

        let sjisData = "ネットワーク演習課題_テスト.txt".data(using: .shiftJIS)!
        let sjisRes = EncodingDetector.detect(bytes: sjisData)
        #expect(sjisRes.encoding == .shiftJIS)
    }

    @Test func asciiTentativeFlag() {
        let ascii = "chapter01_slides.pdf".data(using: .ascii)!
        let res = EncodingDetector.detect(bytes: ascii)
        #expect(res.isTentativeASCII)
        #expect(res.encoding == .utf8)
    }

    @Test func uploadFilenameStrictlyRemainsUTF8NoGBKConversion() {
        // Explicit user requirement: never convert uploaded Mac filenames to Windows GBK.
        let macNFD = "部门_姓名_运维报告.docx".decomposedStringWithCanonicalMapping
        let encoded = EncodingDetector.encodeUploadFilenameUTF8(macNFD)
        let expectedUTF8 = macNFD.precomposedStringWithCanonicalMapping.data(using: .utf8)!
        let gbkBytes = macNFD.precomposedStringWithCanonicalMapping.data(using: RemoteEncodingOption.gb18030.stringEncoding)!
        #expect(encoded == expectedUTF8)
        #expect(encoded != gbkBytes)
    }

    @Test func previewTextRoundTripPreservesGB18030Encoding() {
        let original = "服务器配置说明：中文内容正常保存\nport=21\n"
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let gbkBytes = original.data(using: gbkEnc)!
        let detected = EncodingDetector.detect(bytes: gbkBytes)
        #expect(detected.encoding == .gb18030)
        let decoded = EncodingDetector.decode(gbkBytes, using: detected.encoding)
        #expect(decoded == original)
        let reencoded = decoded.data(using: detected.encoding.stringEncoding)
        #expect(reencoded == gbkBytes)
    }

    @Test func parseMLSDFormat() {
        let raw = """
        type=cdir;modify=20261220080000; .\r
        type=dir;modify=20261221093000; 项目归档\r
        type=file;size=204800;modify=20261228120000;unix.mode=0644; 第四版_发布说明.pptx\r
        """.data(using: .utf8)!

        let parsed = ListingParser.parse(rawData: raw, currentPath: "/data", isMLSD: true)
        #expect(parsed.format == .mlsd)
        #expect(parsed.items.count == 2)
        #expect(parsed.items[0].isDirectory)
        #expect(parsed.items[0].name == "项目归档")
        #expect(parsed.items[1].name == "第四版_发布说明.pptx")
        #expect(parsed.items[1].size == 204800)
        #expect(parsed.items[1].modifiedAt != nil)
    }

    @Test func parseWindowsIISGBKAndPreserveRawBytes() {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        let text = """
        12-20-26  09:15AM       <DIR>          配置模板\r
        12-28-26  03:45PM               512000 第五章_安全协议.pdf\r
        """
        let raw = text.data(using: gbkEnc)!
        let parsed = ListingParser.parse(rawData: raw, currentPath: "/", isMLSD: false, serverClaimsUTF8: true)
        #expect(parsed.format == .windowsDOS)
        #expect(parsed.activeEncoding == .gb18030)
        #expect(parsed.items.count == 2)
        #expect(parsed.items[1].name == "第五章_安全协议.pdf")
        #expect(parsed.items[1].size == 512000)
        #expect(parsed.items[1].rawNameBytes == "第五章_安全协议.pdf".data(using: gbkEnc)!)
    }

    @Test func mixedGBKAndUTF8ListingDecodesBothCleanly() {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding
        var raw = Data()
        raw.append("type=dir;modify=20261220080000; ".data(using: .ascii)!)
        raw.append("作业与实验报告".data(using: gbkEnc)!)
        raw.append("\r\n".data(using: .ascii)!)
        raw.append("type=file;size=44544;modify=20261229064000; ".data(using: .ascii)!)
        raw.append("软件工程项目设计报告模板.doc".data(using: .utf8)!)
        raw.append("\r\n".data(using: .ascii)!)

        let parsed = ListingParser.parse(rawData: raw, currentPath: "/", isMLSD: true, encodingOverride: .auto)
        #expect(parsed.items.count == 2)
        let dirItem = parsed.items.first { $0.isDirectory }
        let docItem = parsed.items.first { !$0.isDirectory }
        #expect(dirItem != nil)
        #expect(docItem != nil)
        #expect(dirItem?.name == "作业与实验报告")
        #expect(docItem?.name == "软件工程项目设计报告模板.doc")
        // Original raw bytes preserved for server commands
        #expect(docItem?.rawNameBytes == "软件工程项目设计报告模板.doc".data(using: .utf8)!)
    }

    @Test func decodeMixedEncodingControlLine() {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding

        // 1. Exact mixed GBK folder + UTF-8 filename 550 error reply
        var errLine = Data()
        errLine.append("550 /(2026-Q4)-PRJ01 ".data(using: .ascii)!)
        errLine.append("网络攻防与渗透测试".data(using: gbkEnc)!)
        errLine.append("/".data(using: .ascii)!)
        errLine.append("软件工程项目设计报告模板.doc".data(using: .utf8)!)
        errLine.append(": Permission denied.".data(using: .ascii)!)
        let expectedErr = "550 /(2026-Q4)-PRJ01 网络攻防与渗透测试/软件工程项目设计报告模板.doc: Permission denied."
        #expect(EncodingDetector.decodeMixedLine(errLine, fallback: .gb18030) == expectedErr)
        #expect(EncodingDetector.decodeMixedLine(errLine, fallback: .utf8) == expectedErr)

        // 2. Mixed GBK folder + UTF-8 subfolder with spaces in PWD reply
        var pwdLine = Data()
        pwdLine.append("257 \"/(2026-Q4)-PRJ01 ".data(using: .ascii)!)
        pwdLine.append("网络攻防与渗透测试".data(using: gbkEnc)!)
        pwdLine.append("/".data(using: .ascii)!)
        pwdLine.append("第 1 次实验".data(using: .utf8)!)
        pwdLine.append("\" is current directory.".data(using: .ascii)!)
        let expectedPwd = "257 \"/(2026-Q4)-PRJ01 网络攻防与渗透测试/第 1 次实验\" is current directory."
        #expect(EncodingDetector.decodeMixedLine(pwdLine, fallback: .gb18030) == expectedPwd)
        #expect(EncodingDetector.decodeMixedLine(pwdLine, fallback: .utf8) == expectedPwd)

        // 3. Pure GBK error message with spaces
        var pureGBK = Data()
        pureGBK.append("550 ".data(using: .ascii)!)
        pureGBK.append("无法打开文件".data(using: gbkEnc)!)
        pureGBK.append(": ".data(using: .ascii)!)
        pureGBK.append("权限不足".data(using: gbkEnc)!)
        let expectedGBK = "550 无法打开文件: 权限不足"
        #expect(EncodingDetector.decodeMixedLine(pureGBK, fallback: .gb18030) == expectedGBK)
        #expect(EncodingDetector.decodeMixedLine(pureGBK, fallback: .utf8) == expectedGBK)

        // 4. Pure UTF-8 control line
        let utf8Text = "550 /资料/实验报告.doc: Permission denied."
        #expect(EncodingDetector.decodeMixedLine(utf8Text.data(using: .utf8)!, fallback: .gb18030) == utf8Text)

        // 5. GBK multibyte character whose trailing byte is 0x5C ('\') must never be split as a delimiter
        let gbkBackslashTrail = Data([0x81, 0x5C])
        let expectedTrailChar = String(data: gbkBackslashTrail, encoding: gbkEnc)!
        var trailLine = Data()
        trailLine.append("550 /".data(using: .ascii)!)
        trailLine.append(gbkBackslashTrail)
        trailLine.append("/".data(using: .ascii)!)
        trailLine.append("实验报告.doc".data(using: .utf8)!)
        trailLine.append(": Denied".data(using: .ascii)!)
        #expect(EncodingDetector.decodeMixedLine(trailLine, fallback: .gb18030) == "550 /\(expectedTrailChar)/实验报告.doc: Denied")
    }

    @Test func gbkTwoByteUTF8CollisionDoesNotMojibake() {
        let gbkEnc = RemoteEncodingOption.gb18030.stringEncoding

        // "欧露" = C5 B7 C2 B6 (valid 2-byte UTF-8: "ŷ¶")
        // "郑炉" = D6 A3 C2 AF (valid 2-byte UTF-8: "֣¯")
        let ouluBytes = Data([0xC5, 0xB7, 0xC2, 0xB6])
        let zhengluBytes = Data([0xD6, 0xA3, 0xC2, 0xAF])
        #expect(String(data: ouluBytes, encoding: gbkEnc) == "欧露")
        #expect(String(data: zhengluBytes, encoding: gbkEnc) == "郑炉")

        // Standalone detection must choose GB18030 rather than 2-byte UTF-8 garbage.
        let ouluDet = EncodingDetector.detect(bytes: ouluBytes, serverClaimsUTF8: true)
        #expect(ouluDet.encoding == .gb18030)
        #expect(EncodingDetector.decode(ouluBytes, using: ouluDet.encoding) == "欧露")

        let zhengluDet = EncodingDetector.detect(bytes: zhengluBytes, serverClaimsUTF8: true)
        #expect(zhengluDet.encoding == .gb18030)
        #expect(EncodingDetector.decode(zhengluBytes, using: zhengluDet.encoding) == "郑炉")

        // Genuine Latin-word UTF-8 filenames remain UTF-8.
        let latinUTF8 = "résumé.pdf".data(using: .utf8)!
        #expect(EncodingDetector.detect(bytes: latinUTF8).encoding == .utf8)

        // Single-entry override must reject 2-byte UTF-8 collisions while keeping real UTF-8 CJK.
        #expect(!EncodingDetector.isConfidentSingleEntryUTF8(ouluBytes))
        #expect(!EncodingDetector.isConfidentSingleEntryUTF8(zhengluBytes))
        #expect(EncodingDetector.isConfidentSingleEntryUTF8("软件工程项目设计报告模板.doc".data(using: .utf8)!))

        // Inside a mixed GBK + UTF-8 directory listing, all three decode cleanly.
        var raw = Data()
        raw.append("type=dir;modify=20261220080000; ".data(using: .ascii)!)
        raw.append("邹延平".data(using: gbkEnc)!)
        raw.append("\r\ntype=dir;modify=20261220080000; ".data(using: .ascii)!)
        raw.append(ouluBytes)
        raw.append("\r\ntype=dir;modify=20261220080000; ".data(using: .ascii)!)
        raw.append(zhengluBytes)
        raw.append("\r\ntype=file;size=44544;modify=20261229064000; ".data(using: .ascii)!)
        raw.append("软件工程项目设计报告模板.doc".data(using: .utf8)!)
        raw.append("\r\n".data(using: .ascii)!)

        let parsed = ListingParser.parse(rawData: raw, currentPath: "/网络安全", isMLSD: true, encodingOverride: .auto)
        let names = Set(parsed.items.map(\.name))
        #expect(names.contains("邹延平"))
        #expect(names.contains("欧露"))
        #expect(names.contains("郑炉"))
        #expect(names.contains("软件工程项目设计报告模板.doc"))
    }

    @Test func parseUnixListingAndHuaweiVRPAndEPLF() {
        let unixRaw = """
        total 48
        drwxr-xr-x 2 root root 4096 Dec 20 10:00 labs
        -rw-r--r-- 1 root root 12345 Dec 28 14:30 release.pdf
        lrwxrwxrwx 1 root root 11 Dec 28 14:31 latest.pdf -> release.pdf
        """.data(using: .utf8)!
        let unixParsed = ListingParser.parse(rawData: unixRaw, currentPath: "/cs", isMLSD: false)
        #expect(unixParsed.format == .unix)
        #expect(unixParsed.items.count == 3)
        let symlink = unixParsed.items.first { $0.name == "latest.pdf" }
        #expect(symlink != nil)
        #expect(symlink?.symlinkTarget == "release.pdf")

        let vrpRaw = """
            0  drw-         -  Dec 20 2026 15:30:00   logfile\r
            1  -rw-     65536  Dec 28 2026 16:00:00   vrpcfg.zip\r
        """.data(using: .utf8)!
        let vrpParsed = ListingParser.parse(rawData: vrpRaw, currentPath: "/", isMLSD: false)
        #expect(vrpParsed.format == .huaweiVRP)
        #expect(vrpParsed.items.count == 2)
        #expect(vrpParsed.items[1].name == "vrpcfg.zip")

        let eplfRaw = "+i1,m1700000000,r,s999,\treadme.txt\r\n".data(using: .utf8)!
        let eplfParsed = ListingParser.parse(rawData: eplfRaw, currentPath: "/", isMLSD: false)
        #expect(eplfParsed.format == .eplf)
        #expect(eplfParsed.items.first?.name == "readme.txt")
    }

    @Test func mdtmTimezoneCalibration() {
        let naive = TimeCalibrator.parseUTCCompactTimestamp("20261228160000")!
        let mdtmUTC = TimeCalibrator.parseUTCCompactTimestamp("20261228080000")!
        let offset = TimeCalibrator.computeTimezoneOffset(naiveListDate: naive, mdtmUTCDate: mdtmUTC)
        #expect(offset == 8 * 3600)
        let calibrated = TimeCalibrator.applyServerOffset(naive, offsetSeconds: offset!)
        #expect(calibrated == mdtmUTC)
    }

    @Test func pasvPrivateIPCorrection() {
        let fixed1 = FTPClientEngine.resolveEffectivePASVIP(returnedIP: "0.0.0.0", controlPeerIP: "202.114.1.20")
        #expect(fixed1 == "202.114.1.20")

        let fixed2 = FTPClientEngine.resolveEffectivePASVIP(returnedIP: "192.168.10.5", controlPeerIP: "202.114.1.20")
        #expect(fixed2 == "202.114.1.20")

        let keepLAN = FTPClientEngine.resolveEffectivePASVIP(returnedIP: "192.168.10.5", controlPeerIP: "192.168.10.5")
        #expect(keepLAN == "192.168.10.5")

        #expect(FTPClientEngine.parseEPSVPort("Entering Extended Passive Mode (|||41234|)") == 41234)
        let pasv = FTPClientEngine.parsePASVEndpoint("Entering Passive Mode (10,0,0,1,195,149)")
        #expect(pasv?.ip == "10.0.0.1")
        #expect(pasv?.port == 195 * 256 + 149)
    }

    @Test func preparedFuzzyQueryMatchesDirectScoreAndHandlesUnicodeAndBoundaries() {
        #expect(FuzzyMatcher.prepare("") == nil)
        #expect(FuzzyMatcher.prepare("   \t\n  ") == nil)

        let cases: [(query: String, name: String, path: String)] = [
            ("rpt", "quarterly_report_2026.pdf", "/docs/finance/quarterly_report_2026.pdf"),
            ("fin pdf", "annual_summary.pdf", "/finance/2026/annual_summary.pdf"),
            ("zwfa", "中文方案_v2.md", "/项目/中文方案_v2.md"),
            ("方案", "中文方案_v2.md", "/项目/中文方案_v2.md"),
            ("missing_xyz", "hello_world.txt", "/tmp/hello_world.txt")
        ]
        for c in cases {
            let py = FuzzyMatcher.pinyinKeys(for: c.name)
            let direct = FuzzyMatcher.score(query: c.query, name: c.name, path: c.path, pinyinFull: py.full, pinyinInitials: py.initials)
            let prepared = FuzzyMatcher.prepare(c.query).flatMap {
                FuzzyMatcher.score(prepared: $0, name: c.name, path: c.path, pinyinFull: py.full, pinyinInitials: py.initials)
            }
            #expect(direct == prepared)
        }
    }

    @Test func safeLocalComponentBlocksTraversalAndSeparators() {
        #expect(ListingParser.safeLocalComponent("") == nil)
        #expect(ListingParser.safeLocalComponent("   ") == nil)
        #expect(ListingParser.safeLocalComponent(".") == nil)
        #expect(ListingParser.safeLocalComponent("..") == nil)
        #expect(ListingParser.safeLocalComponent("../evil.txt") == nil)
        #expect(ListingParser.safeLocalComponent("dir/file.txt") == nil)
        #expect(ListingParser.safeLocalComponent("dir\\file.txt") == nil)
        #expect(ListingParser.safeLocalComponent("bad\0name.txt") == nil)
        #expect(ListingParser.safeLocalComponent("正常报告_2026.pdf") == "正常报告_2026.pdf")
    }

    @Test func multiEndpointComputeSegmentsBoundaryCases() {
        #expect(MultiEndpointDownloader.computeSegments(totalSize: 0, endpointCount: 4).isEmpty)
        #expect(MultiEndpointDownloader.computeSegments(totalSize: 100_000, endpointCount: 4).isEmpty)

        // Prime odd byte count should cover every single byte without gaps or overlaps.
        let total: Int64 = 1_048_573
        let segs = MultiEndpointDownloader.computeSegments(totalSize: total, endpointCount: 16)
        #expect(segs.count <= 8)
        #expect(segs.count >= 2)
        var cursor: Int64 = 0
        for s in segs {
            #expect(s.start == cursor)
            #expect(s.length > 0)
            cursor += s.length
        }
        #expect(cursor == total)
    }

    @Test func normalizeRemotePathPreservesTrailingSpacesAndMLSDParsesSymlinkDirs() {
        #expect(ListingParser.normalizeRemotePath("   ") == "/")
        #expect(ListingParser.normalizeRemotePath("\r\n") == "/")
        #expect(ListingParser.normalizeRemotePath("/课程/第1周 ") == "/课程/第1周 ")
        #expect(ListingParser.normalizeRemotePath("/课程/第1周 /") == "/课程/第1周 ")
        #expect(ListingParser.normalizeRemotePath("docs/folder ") == "/docs/folder ")

        let mlsdRaw = """
        type=OS.unix=slink;perm=el;modify=20261229080000; linkdir\r
        type=OS.unix=slink;perm=r;modify=20261229080000; linkfile\r
        type=dir;modify=20261229080000; realdir\r
        type=file;size=42;modify=20261229080000; a.txt\r
        """.data(using: .utf8)!
        let parsed = ListingParser.parse(rawData: mlsdRaw, currentPath: "/", isMLSD: true)
        let linkDir = parsed.items.first { $0.name == "linkdir" }
        let linkFile = parsed.items.first { $0.name == "linkfile" }
        #expect(linkDir?.isSymlink == true)
        #expect(linkDir?.isDirectory == true)
        #expect(linkFile?.isSymlink == true)
        #expect(linkFile?.isDirectory == false)
    }
}
