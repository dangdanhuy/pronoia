import CreateML
import Foundation

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let algo = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "bert"
let train = try MLDataTable(contentsOf: dir.appendingPathComponent("data/train.json"))
let dev = try MLDataTable(contentsOf: dir.appendingPathComponent("data/dev.json"))
let test = try MLDataTable(contentsOf: dir.appendingPathComponent("data/test.json"))
let algorithm: MLTextClassifier.ModelAlgorithmType
switch algo {
case "bert": algorithm = .transferLearning(.bertEmbedding, revision: 1)
default: algorithm = .maxEnt(revision: 1)
}
let params = MLTextClassifier.ModelParameters(validation: .table(dev, textColumn: "text", labelColumn: "label"), algorithm: algorithm, language: .english)
let start = Date()
let model = try MLTextClassifier(trainingData: train, textColumn: "text", labelColumn: "label", parameters: params)
print("trained \(algo) in \(Int(Date().timeIntervalSince(start)))s")
print("train acc \(1 - model.trainingMetrics.classificationError)  dev acc \(1 - model.validationMetrics.classificationError)")
let ev = model.evaluation(on: test, textColumn: "text", labelColumn: "label")
print("test acc \(1 - ev.classificationError)")
print(ev.confusion)
try model.write(to: dir.appendingPathComponent(algo == "bert" ? "NeedsAnswer.mlmodel" : "NeedsAnswer-\(algo).mlmodel"), metadata: MLModelMetadata(author: "Pronoia", shortDescription: "Does a spoken line need an answer? answer / skip", version: "1"))
