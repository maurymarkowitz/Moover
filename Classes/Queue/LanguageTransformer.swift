//
//  LanguageTransformer.swift
//  Moover
//
//  Created by Damiano Galassi on 11/11/2017.
//

import Foundation
import MP42Foundation

class LanguageTransformer : ValueTransformer {


    override class func transformedValueClass() -> Swift.AnyClass {
        return NSString.self
    }

    override class func allowsReverseTransformation() -> Bool {
        return true
    }

    override func transformedValue(_ value: Any?) -> Any? {
        let code = value as! String
        let lang = MP42Languages.defaultManager.practicalLanguageName(for: code)
        return lang
    }

    override func reverseTransformedValue(_ value: Any?) -> Any? {
        let lang = value as! String
        let code = MP42Languages.defaultManager.practicalLanguageTag(for: lang)
        return code
    }

}
