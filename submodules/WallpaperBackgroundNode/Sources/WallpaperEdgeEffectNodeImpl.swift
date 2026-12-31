import Foundation
import UIKit
import AsyncDisplayKit
import Display
import GradientBackground
import EdgeEffect
import SwiftSignalKit
import ComponentFlow
import ComponentDisplayAdapters

final class WallpaperEdgeEffectNodeImpl: ASDisplayNode, WallpaperEdgeEffectNode {
    private struct Params: Equatable {
        let rect: CGRect
        let edge: WallpaperEdgeEffectEdge
        let alpha: CGFloat
        let blur: Bool
        let containerSize: CGSize
        let blurConfig: GGEdgeBlurConfig
        
        init(rect: CGRect, edge: WallpaperEdgeEffectEdge, alpha: CGFloat, blur: Bool, containerSize: CGSize, blurConfig: GGEdgeBlurConfig) {
            self.rect = rect
            self.edge = edge
            self.alpha = alpha
            self.blur = blur
            self.containerSize = containerSize
            self.blurConfig = blurConfig
        }
    }
    
    private var gradientNode: GradientBackgroundNode.CloneNode?
    private let patternImageLayer: EffectImageLayer.CloneLayer
    private let contentNode: ASDisplayNode
    
    private let containerNode: ASDisplayNode
    private let containerMaskingNode: ASDisplayNode
    private let overlayNode: ASDisplayNode
    private let maskView: UIImageView
    
    private var blurView: VariableBlurView?
    private var edgeBlurObserver: NSObjectProtocol?
    
    private weak var parentNode: WallpaperBackgroundNodeImpl?
    private var index: Int?
    private var params: Params?
    
    private var isInverted: Bool = false
    
    init(parentNode: WallpaperBackgroundNodeImpl) {
        self.parentNode = parentNode
        
        if let gradientBackgroundNode = parentNode.gradientBackgroundNode {
            self.gradientNode = GradientBackgroundNode.CloneNode(parentNode: gradientBackgroundNode, isDimmed: false)
        } else {
            self.gradientNode = nil
        }
        
        self.patternImageLayer = EffectImageLayer.CloneLayer(parentLayer: parentNode.patternImageLayer)
        
        self.contentNode = ASDisplayNode()
        
        self.containerNode = ASDisplayNode()
        self.containerNode.anchorPoint = CGPoint()
        self.containerNode.clipsToBounds = true
        
        self.containerMaskingNode = ASDisplayNode()
        self.containerMaskingNode.layer.allowsGroupOpacity = true
        self.containerMaskingNode.addSubnode(self.containerNode)
        
        self.overlayNode = ASDisplayNode()
        
        self.maskView = UIImageView()
        
        super.init()
        
        self.containerNode.addSubnode(self.contentNode)
        if let gradientNode = self.gradientNode {
            self.containerNode.addSubnode(gradientNode)
        }
        //self.containerMaskingNode.layer.addSublayer(self.patternImageLayer)
        
        self.addSubnode(self.containerMaskingNode)
        self.containerMaskingNode.view.mask = self.maskView
        
        self.containerNode.addSubnode(self.overlayNode)
        
        self.index = parentNode.edgeEffectNodes.add(Weak(self))

        self.edgeBlurObserver = NotificationCenter.default.addObserver(forName: GGEdgeBlurConfig.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, let params = self.params else {
                return
            }
            let updatedConfig = GGEdgeBlurConfig.current()
            if updatedConfig != params.blurConfig {
                let updated = Params(rect: params.rect, edge: params.edge, alpha: params.alpha, blur: params.blur, containerSize: params.containerSize, blurConfig: updatedConfig)
                self.params = updated
                self.updateImpl(rect: updated.rect, edge: updated.edge, alpha: updated.alpha, blur: updated.blur, containerSize: updated.containerSize, blurConfig: updated.blurConfig, transition: .animated(duration: 0.2, curve: .easeInOut))
            }
        }
    }
    
    deinit {
        if let index = self.index, let parentNode = self.parentNode {
            parentNode.edgeEffectNodes.remove(index)
        }
        if let observer = self.edgeBlurObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    
    func updateGradientNode() {
        if let gradientBackgroundNode = self.parentNode?.gradientBackgroundNode {
            if self.gradientNode == nil {
                let gradientNode = GradientBackgroundNode.CloneNode(parentNode: gradientBackgroundNode, isDimmed: false)
                self.gradientNode = gradientNode
                self.containerNode.insertSubnode(gradientNode, at: 0)
                
                if let params = self.params {
                    self.updateImpl(rect: params.rect, edge: params.edge, alpha: params.alpha, blur: params.blur, containerSize: params.containerSize, blurConfig: params.blurConfig, transition: .immediate)
                }
            }
        } else {
            if let gradientNode = self.gradientNode {
                self.gradientNode = nil
                gradientNode.removeFromSupernode()
            }
        }
    }
    
    func updatePattern(isInverted: Bool) {
        if self.isInverted != isInverted {
            self.isInverted = isInverted
            
            self.overlayNode.backgroundColor = isInverted ? .black : .clear
        }
    }
    
    func updateContents() {
        guard let parentNode = self.parentNode else {
            return
        }
        self.contentNode.contents = parentNode.contentNode.contents
        self.contentNode.contentMode = parentNode.contentNode.contentMode
        self.contentNode.backgroundColor = parentNode.contentNode.backgroundColor
        self.contentNode.alpha = parentNode.contentNode.alpha
        self.contentNode.isHidden = parentNode.contentNode.isHidden
    }
    
    func update(rect: CGRect, edge: WallpaperEdgeEffectEdge, alpha: CGFloat, blur: Bool, containerSize: CGSize, transition: ContainedViewLayoutTransition) {
        let blurConfig = GGEdgeBlurConfig.current()
        let params = Params(rect: rect, edge: edge, alpha: alpha, blur: blur, containerSize: containerSize, blurConfig: blurConfig)
        if self.params != params {
            self.params = params
            self.updateImpl(rect: params.rect, edge: params.edge, alpha: params.alpha, blur: params.blur, containerSize: params.containerSize, blurConfig: params.blurConfig, transition: transition)
        }
    }
    
    private func updateImpl(rect: CGRect, edge: WallpaperEdgeEffectEdge, alpha: CGFloat, blur: Bool, containerSize: CGSize, blurConfig: GGEdgeBlurConfig, transition: ContainedViewLayoutTransition) {
        let mode: GGEdgeBlurConfig.Mode = (edge.edge == .top) ? blurConfig.chatTopMode : blurConfig.chatBottomMode

        transition.updateFrame(node: self.containerMaskingNode, frame: CGRect(origin: CGPoint(), size: rect.size))
        transition.updateBounds(node: self.containerNode, bounds: CGRect(origin: CGPoint(x: rect.minX, y: rect.minY), size: rect.size))
        
        if self.maskView.image?.size.height != edge.size {
            self.maskView.image = EdgeEffectView.generateEdgeGradient(baseHeight: edge.size, isInverted: edge.edge == .bottom)
        }
        
        let resolvedMaskAlpha: CGFloat
        let resolvedBlurEnabled: Bool
        let resolvedBlurRadius: CGFloat
        let resolvedBackdropScale: CGFloat
        let resolvedGradient: VariableBlurEffect.Gradient
        let resolvedBlurHeight: CGFloat

        switch mode {
        case .off:
            resolvedMaskAlpha = 0.0
            resolvedBlurEnabled = false
            resolvedBlurRadius = 1.0
            resolvedBackdropScale = 0.5
            resolvedGradient = EdgeEffectView.generateEdgeGradientData(baseHeight: max(1.0, edge.size))
            resolvedBlurHeight = max(1.0, edge.size)
        case .iosBlur:
            resolvedMaskAlpha = blurConfig.tintAlpha
            resolvedBlurEnabled = true
            resolvedBlurRadius = blurConfig.blurRadius
            resolvedBackdropScale = blurConfig.highQuality ? 0.75 : 0.45
            resolvedBlurHeight = max(1.0, rect.size.height)
            resolvedGradient = blurConfig.makeBlurGradient(baseHeight: resolvedBlurHeight)
        case .standard:
            resolvedMaskAlpha = alpha
            resolvedBlurEnabled = blur
            resolvedBlurRadius = 1.0
            resolvedBackdropScale = 0.5
            resolvedBlurHeight = max(edge.size, rect.size.height - 24.0)
            resolvedGradient = EdgeEffectView.generateEdgeGradientData(baseHeight: max(1.0, edge.size))
        }

        self.containerMaskingNode.alpha = resolvedMaskAlpha
        self.containerMaskingNode.isHidden = resolvedMaskAlpha <= 0.001
        
        let maskFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: rect.size)
        ComponentTransition(transition).setPosition(view: self.maskView, position: maskFrame.center)
        ComponentTransition(transition).setBounds(view: self.maskView, bounds: CGRect(origin: CGPoint(), size: maskFrame.size))
        
        transition.updateFrame(node: self.overlayNode, frame: CGRect(origin: CGPoint(), size: containerSize))
        
        if let gradientNode = self.gradientNode {
            transition.updateFrame(node: gradientNode, frame: CGRect(origin: CGPoint(), size: containerSize))
        }
        transition.updateFrame(layer: self.patternImageLayer, frame: CGRect(origin: CGPoint(x: -rect.minX, y: -rect.minY), size: containerSize))
        
        transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: containerSize))
        
        if resolvedBlurEnabled {
            let blurFrame = CGRect(origin: CGPoint(x: 0.0, y: edge.edge == .bottom ? (rect.size.height - resolvedBlurHeight) : 0.0), size: CGSize(width: rect.size.width, height: resolvedBlurHeight))
            let blurView: VariableBlurView
            if let current = self.blurView, current.maxBlurRadius == resolvedBlurRadius, current.backdropScale == resolvedBackdropScale {
                blurView = current
            } else {
                self.blurView?.removeFromSuperview()
                blurView = VariableBlurView(maxBlurRadius: resolvedBlurRadius, backdropScale: resolvedBackdropScale)
                self.view.insertSubview(blurView, at: 0)
                self.blurView = blurView
            }
            blurView.update(
                size: blurFrame.size,
                constantHeight: mode == .iosBlur ? blurFrame.height : edge.size,
                isInverted: edge.edge == .bottom,
                gradient: resolvedGradient,
                transition: transition
            )
            transition.updateFrame(view: blurView, frame: blurFrame)
        } else if let blurView = self.blurView {
            self.blurView = nil
            blurView.removeFromSuperview()
        }
    }
}
