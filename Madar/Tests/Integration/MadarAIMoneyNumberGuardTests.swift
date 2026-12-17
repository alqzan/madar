import XCTest
@testable import Madar

final class MadarAIMoneyNumberGuardTests: XCTestCase {
    func testGeneratedMoneyAnswersRejectDigitAndSpelledNumbersInEnglishAndArabic() {
        XCTAssertTrue(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("You spent five hundred dollars"))
        XCTAssertTrue(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("about twenty percent higher"))
        XCTAssertTrue(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("ارتفع الإنفاق بنحو عشرة بالمئة"))
        XCTAssertTrue(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("صرف ٢٥٠ ريالًا"))
    }

    func testQualitativeMoneyAnswerWithoutNumericClaimsIsAllowed() {
        XCTAssertFalse(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("المطاعم هي التصنيف الأبرز مقارنة بالفترة السابقة"))
    }
}

final class MadarAIMoneyNumberWordsTests: XCTestCase {
    func testArabicQuantityWordsAreRefused() {
        for text in ["صرفت اربعة", "نحو مائة ريال", "عشرات المرات", "آلاف الريالات", "ألفين ريال", "مئتين"] {
            XCTAssertTrue(MadarAIInsightGenerator.containsUnsupportedMoneyNumber(text), text)
        }
        XCTAssertFalse(MadarAIInsightGenerator.containsUnsupportedMoneyNumber("أكثر الفئات إنفاقًا هي الطعام"))
    }
}
