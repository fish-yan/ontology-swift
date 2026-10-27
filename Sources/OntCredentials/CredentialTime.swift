extension VerifiableCredential {
    /// Go compares whole Unix seconds and accepts the expiration second itself.
    public func validateExpiration(at unixSeconds: Int64) throws {
        guard !expirationDate.isEmpty else { return }
        guard unixSeconds <= (try CredentialUTCDate.parse(expirationDate)) else {
            throw CredentialValidationError.expired
        }
    }

    public func validateIssuance(at unixSeconds: Int64) throws {
        guard unixSeconds >= (try CredentialUTCDate.parse(issuanceDate)) else {
            throw CredentialValidationError.notYetValid
        }
    }
}

extension CredentialJWTClaims {
    /// Zero has Go's legacy "no expiration" meaning, including an omitted exp.
    public func validateExpiration(at unixSeconds: Int64) throws {
        guard expiration == 0 || unixSeconds <= expiration else { throw CredentialValidationError.expired }
    }

    public func validateIssuance(at unixSeconds: Int64) throws {
        guard notBefore == 0 || unixSeconds >= notBefore, issuedAt == 0 || unixSeconds >= issuedAt else {
            throw CredentialValidationError.notYetValid
        }
    }
}

extension CredentialJWT {
    public func validateExpiration(at unixSeconds: Int64) throws {
        guard let payload else { throw CredentialValidationError.missingPayload }
        try payload.validateExpiration(at: unixSeconds)
    }

    public func validateIssuance(at unixSeconds: Int64) throws {
        guard let payload else { throw CredentialValidationError.missingPayload }
        try payload.validateIssuance(at: unixSeconds)
    }
}

// Matches time.Parse("2006-01-02T15:04:05Z", text). The Go layout accepts a
// one-digit hour and an optional comma/period fraction; Unix() drops fractions.
// Integer proleptic Gregorian arithmetic avoids locale, calendar-cutover and
// floating-point Date behavior, particularly for year zero and pre-1970 dates.
enum CredentialUTCDate {
    static func format(_ unixSeconds: Int64) throws -> String {
        // The JSON credential UTC layout has a four-digit year. Go formats
        // arbitrary int64 times into strings that its own parser rejects.
        guard (-62_167_219_200...253_402_300_799).contains(unixSeconds) else {
            throw CredentialValidationError.invalidTimestamp(String(unixSeconds))
        }
        var days = unixSeconds / 86_400
        var seconds = unixSeconds % 86_400
        if seconds < 0 {
            days -= 1
            seconds += 86_400
        }
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        var year = yearOfEra + era * 400
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let marchMonth = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * marchMonth + 2) / 5 + 1
        let month = marchMonth + (marchMonth < 10 ? 3 : -9)
        year += month <= 2 ? 1 : 0
        func padded(_ value: Int64, _ width: Int = 2) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return padded(year, 4) + "-" + padded(month) + "-" + padded(day) + "T"
            + padded(seconds / 3600) + ":" + padded(seconds / 60 % 60) + ":" + padded(seconds % 60) + "Z"
    }

    static func parse(_ text: String) throws -> Int64 {
        let bytes = Array(text.utf8)
        var index = 0
        func invalid() -> CredentialValidationError { .invalidTimestamp(text) }
        func number(_ count: Int) throws -> Int64 {
            guard index <= bytes.count - count else { throw invalid() }
            var result: Int64 = 0
            for _ in 0..<count {
                let byte = bytes[index]
                guard (48...57).contains(byte) else { throw invalid() }
                result = result * 10 + Int64(byte - 48)
                index += 1
            }
            return result
        }
        func separator(_ byte: UInt8) throws {
            guard index < bytes.count, bytes[index] == byte else { throw invalid() }
            index += 1
        }
        let year = try number(4)
        try separator(45)
        let month = try number(2)
        try separator(45)
        let day = try number(2)
        try separator(84)
        var hour = try number(1)
        if index < bytes.count, (48...57).contains(bytes[index]) { hour = hour * 10 + (try number(1)) }
        try separator(58)
        let minute = try number(2)
        try separator(58)
        let second = try number(2)
        if index < bytes.count, bytes[index] == 44 || bytes[index] == 46 {
            index += 1
            let start = index
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
            guard index > start else { throw invalid() }
        }
        try separator(90)
        guard index == bytes.count, (1...12).contains(month), (0...23).contains(hour),
            (0...59).contains(minute), (0...59).contains(second)
        else { throw invalid() }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths: [Int64] = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day >= 1, day <= lengths[Int(month - 1)] else { throw invalid() }
        let adjustedYear = year - (month <= 2 ? 1 : 0)
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let marchMonth = month + (month > 2 ? -3 : 9)
        let dayOfYear = (153 * marchMonth + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        return days * 86_400 + hour * 3600 + minute * 60 + second
    }
}
