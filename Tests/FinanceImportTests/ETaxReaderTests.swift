import XCTest
@testable import FinanceImport
@testable import FinanceCore

/// Version 2.1: E-Steuerauszug (eCH-0196) aus den PDF417-Barcodes eines PDFs lesen – mit einem fiktiven Beispiel
/// (OpenSteuerAuszug, MIT) und einem synthetischen zlib-Datensatz.
final class ETaxReaderTests: XCTestCase {
    var fixtures: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures") }

    /// zlib(XML) aus dem PDF417-Testvektor in FinanceCoreTests (gleiche Bytes).
    static let zlibBase64 = "eNptkMFOwzAQRO/9Csv3xI5bSouSVCVSmyOCULiadEUsEruKN00+n3VpEQcsS9a+8Y7Hm26mrmVn6L1xNuNJLDkDW7ujsZ8Zf6120Ypv8lmKenpBjdCBRUYt1me8QTw9CDGOYwx1E9eNuAgCijKSyXopFGfmmPGilKvF+v5d/q5EzRdKqiWdCWfk/QS9cXQ1QM5Ol2rXu+6HkBvtG6/clSYqCu21thiyb/dk5VC3lZ4Ouh2AvkNvxVJe+b533j/DGewA2yD+Lz1mPCg36c1gU7o2DISMi1YbSjWP70jvjHX94TY7pXieGuvR4IBEmNUdZajA44e2X1zkqfg7xnz2DQj+doM="

    func testInflatesZlibWithChecksum() throws {
        let bytes = [UInt8](try XCTUnwrap(Data(base64Encoded: Self.zlibBase64)))
        let xml = try XCTUnwrap(ETaxReader.inflate(bytes))
        let text = String(decoding: xml, as: UTF8.self)
        XCTAssertTrue(text.contains("<taxStatement"), text)
        XCTAssertTrue(text.contains(#"canton="AG""#))
        // Beschädigte Prüfsumme wird nicht stillschweigend akzeptiert (Rückfall auf rohes Deflate scheitert ebenfalls)
        var broken = bytes
        broken[broken.count - 1] ^= 0xFF
        if let out = ETaxReader.inflate(broken) { XCTAssertNotEqual(out, xml) }
        let (statement, _) = try ETaxReader.statement(fromBarcodeBytes: bytes)
        XCTAssertEqual(statement.taxPeriod, 2026)
        XCTAssertEqual(statement.institution, "Testbank")
    }

    func testRecognizesTaxStatementText() {
        XCTAssertTrue(ETaxReader.looksLikeTaxStatement(text: "E-Steuerauszug 2026 – Saxo Bank (Schweiz) AG"))
        XCTAssertTrue(ETaxReader.looksLikeTaxStatement(text: "Steuerwert per 31.12.   Verrechnungssteuer"))
        XCTAssertFalse(ETaxReader.looksLikeTaxStatement(text: "Kontoauszug Dezember 2026  Saldo per 31.12.2026"))
    }

    func testReadsBarcodesOfSamplePDF() throws {
        let url = fixtures.appendingPathComponent("etax-beispiel-opensteuerauszug.pdf")
        let result: ETaxReader.Result
        do { result = try ETaxReader.read(url) } catch {
            XCTFail("Barcode-Leser: \(error.localizedDescription)\n" + ETaxReader.diagnose(url).joined(separator: "\n"))
            return
        }
        print("E-Steuerauszug gelesen über: \(result.source)")
        XCTAssertEqual(result.statement.id, "CH19334IBKRU12349876X2025123101")
        XCTAssertEqual(result.statement.taxPeriod, 2025)
        XCTAssertEqual(result.statement.totalTaxValue, Decimal(string: "39351.02"))
        XCTAssertEqual(result.statement.allSecurities.first?.isin, "US9220427424")
        XCTAssertEqual(result.statement.allSecurities.first?.taxValue?.quantity, 200)
        XCTAssertEqual(result.statement.bankAccounts.count, 2)
        XCTAssertEqual(result.findings.filter { $0.level == .warning }.map(\.text), [])
    }
}
