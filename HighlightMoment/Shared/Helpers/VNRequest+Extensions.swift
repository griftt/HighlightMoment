//
//  VNRequest+Extensions.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Vision

extension VNRequest {
    private struct AssociatedKeys {
        static var customUserObject = "customUserObject"
    }
    
    var u: CodeRequestUserContext {
        return CodeRequestUserContext(base: self)
    }
    
    class CodeRequestUserContext {
        let base: VNRequest
        init(base: VNRequest) { self.base = base }
        
        var customUserObject: Any? {
            get { objc_getAssociatedObject(base, &AssociatedKeys.customUserObject) }
            set { objc_setAssociatedObject(base, &AssociatedKeys.customUserObject, newValue, .OBJC_ASSOCIATION_RETAIN) }
        }
    }
}

