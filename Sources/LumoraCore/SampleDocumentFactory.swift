import Foundation
import CoreGraphics
import CoreText

/// Generates a small multi-page PDF (with real, selectable text) so the whole
/// reader UI — outline, thumbnails, search, drawing — is demoable and testable
/// without an external file. Pure CoreGraphics/CoreText: works on macOS & iPad.
public enum SampleDocumentFactory {

    public static func makePDF(pageCount: Int = 8) -> Data? {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        for i in 1...pageCount {
            ctx.beginPDFPage(nil)
            drawPage(ctx: ctx, page: i, total: pageCount)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    private static let pageContents: [Int: [String]] = [
        1: ["第一章 机器学习概览",
            "机器学习（Machine Learning）是人工智能的一个分支，致力于让计算机系统能够从数据中自动学习并提取规律，而无需被显式编程。",
            "典型的机器学习流程包括：数据采集、数据预处理、特征工程、模型训练、模型评估与调优。",
            "常见的学习范式有监督学习、无监督学习、半监督学习与强化学习。"],
        2: ["第二章 线性模型",
            "线性模型是机器学习中最基础且最重要的一类模型，包括线性回归与逻辑回归。",
            "线性回归通过最小化预测值与真实值之间的平方误差来拟合数据；",
            "逻辑回归则在线性回归的基础上套一层 Sigmoid 函数，用于二分类任务。",
            "正则化（Regularization）可防止模型过拟合，常见的有 L1 正则与 L2 正则。"],
        3: ["第三章 神经网络基础",
            "感知机是神经网络的最小单元，多层感知机通过隐藏层学习非线性特征。",
            "反向传播算法（Backpropagation）利用链式法则高效计算损失函数对各参数的梯度。",
            "现代深度学习在 CNN、RNN 与 Transformer 架构上取得了突破。"],
        4: ["第四章 模型评估与调优",
            "分类任务常用准确率、精确率、召回率与 F1 分数衡量；回归任务常用 MSE、MAE 与 R²。",
            "交叉验证（Cross-Validation）用于评估模型的泛化能力并防止过拟合。",
            "网格搜索与随机搜索是常见的超参数调优方法。"],
        5: ["第五章 无监督学习",
            "无监督学习不依赖标签数据，常见任务包括聚类、降维与异常检测。",
            "K-Means 聚类通过迭代更新簇中心来划分数据；主成分分析（PCA）则用于降维。",
            "AutoEncoder 可用于特征提取与数据压缩。"],
        6: ["第六章 深度学习简介",
            "卷积神经网络（CNN）在计算机视觉任务中表现优异；",
            "循环神经网络（RNN）与长短期记忆网络（LSTM）擅长处理序列数据；",
            "注意力机制（Attention）与 Transformer 架构推动了大语言模型的发展。"],
        7: ["第七章 强化学习",
            "强化学习通过与环境交互，根据奖励信号学习最优策略。",
            "Q 学习、策略梯度与 PPO 是常见的强化学习算法。",
            "AlphaGo 等系统证明了强化学习在复杂博弈中的潜力。"],
        8: ["附录：数学基础回顾",
            "线性代数：向量、矩阵、特征值分解与奇异值分解。",
            "概率论与数理统计：条件概率、贝叶斯定理、最大似然估计。",
            "优化理论：梯度下降、随机梯度下降与 Adam 优化器。"]
    ]

    private static func drawPage(ctx: CGContext, page: Int, total: Int) {
        let w: CGFloat = 595, h: CGFloat = 842
        let marginX: CGFloat = 60
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let titleFont = CTFontCreateWithName("Helvetica-Bold" as CFString, 17, nil)
        let bodyFont = CTFontCreateWithName("Helvetica" as CFString, 12.5, nil)
        let lineH: CGFloat = 18
        let darkText = CGColor(gray: 0.12, alpha: 1)
        let bodyText = CGColor(gray: 0.30, alpha: 1)
        let footText = CGColor(gray: 0.55, alpha: 1)

        var y: CGFloat = h - 70

        if let lines = pageContents[page] {
            drawText(lines[0], font: titleFont, color: darkText, x: marginX, baselineY: y, in: ctx)
            y -= lineH * 1.8
            for lineText in lines.dropFirst() {
                drawText(lineText, font: bodyFont, color: bodyText, x: marginX, baselineY: y, in: ctx)
                y -= lineH
            }
        }

        let foot = "第 \(page) / \(total) 页 — Lumora 示例文档"
        let footLine = makeLine(foot, font: bodyFont, color: footText)
        let footW = CGFloat(CTLineGetTypographicBounds(footLine, nil, nil, nil))
        ctx.textPosition = CGPoint(x: (w - footW) / 2, y: 30)
        CTLineDraw(footLine, ctx)
    }

    private static func makeLine(_ text: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    private static func drawText(_ text: String, font: CTFont, color: CGColor,
                                 x: CGFloat, baselineY: CGFloat, in ctx: CGContext) {
        let line = makeLine(text, font: font, color: color)
        ctx.textPosition = CGPoint(x: x, y: baselineY)
        CTLineDraw(line, ctx)
    }
}
