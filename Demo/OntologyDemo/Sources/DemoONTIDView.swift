import SwiftUI

struct DemoONTIDView: View {
    @ObservedObject var model: DemoModel
    @State private var presentation: DemoReviewedTransaction?

    var body: some View {
        Form {
            Section {
                TextField("did:ont:…", text: $model.ontIDText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("ontid.identity").disabled(model.busy != nil)
                Button("生成新的 ONT ID") { Task { await model.generateONTID() } }
                    .accessibilityIdentifier("ontid.generate").disabled(model.busy != nil)
                Button("查询注册状态") { Task { await model.queryONTID() } }
                    .accessibilityIdentifier("ontid.query")
                    .disabled(model.busy != nil || model.ontIDText.isEmpty || model.endpointText.isEmpty)
                if let status = model.ontIDStatus {
                    Text(status.message).accessibilityIdentifier("ontid.status")
                }
            } header: {
                Text("ONT ID 标识")
            } footer: {
                Text("生成只发生在本地。状态来自当前节点；空文档可能表示未注册或已撤销，查询失败时状态未知。")
            }
            Section {
                TextField("Gas price", text: $model.gasPriceText).keyboardType(.numberPad)
                    .accessibilityIdentifier("ontid.gasPrice").disabled(model.busy != nil)
                TextField("Gas limit", text: $model.gasLimitText).keyboardType(.numberPad)
                    .accessibilityIdentifier("ontid.gasLimit").disabled(model.busy != nil)
                Button("构造并审阅注册交易") { Task { presentation = await model.prepareONTID() } }
                    .accessibilityIdentifier("ontid.prepare")
                    .disabled(model.busy != nil || model.wallet?.isStored != true || model.ontIDText.isEmpty)
            } header: {
                Text("公钥注册")
            } footer: {
                Text("当前已保存钱包同时作为注册所有者和付款人。Gas 为演示值，需按网络调整并准备 ONG。构造、签名均不广播；审阅后须再次确认才提交。")
            }
            DemoReceiptSection(model: model)
            DemoStatusSection(model: model)
        }
        .navigationTitle("ONT ID")
        .demoKeyboardToolbar()
        .sheet(item: $presentation) { review in DemoReviewView(model: model, review: review) }
    }
}
