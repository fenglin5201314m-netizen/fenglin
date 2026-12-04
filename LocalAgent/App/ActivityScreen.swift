import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
struct ActivityScreen: View {
    @EnvironmentObject private var store: AgentStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("能力状态") {
                    CapabilityNotice()
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    Label("文件操作需要逐次确认", systemImage: "checkmark.shield")
                    Text("只显示服务实际记录的活动。界面不会模拟执行结果、补写日志或把模型文字当作终端输出。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !store.status.isEmpty {
                    Section("当前状态") {
                        HStack(alignment: .top, spacing: 10) {
                            if store.isBusy { ProgressView() }
                            Text(store.status).textSelection(.enabled)
                        }
                    }
                }
                Section("操作记录 · 最新在前") {
                    if store.activities.isEmpty {
                        NativeEmptyState(title: "暂无活动", systemImage: "clock", detail: "实际的读取和审批记录会显示在这里。")
                    } else {
                        ForEach(store.activities) { activity in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "circle.fill")
                                    .font(.system(size: 6))
                                    .foregroundStyle(.indigo)
                                    .padding(.top, 7)
                                Text(activity.text)
                                    .font(.subheadline)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("活动")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("完成") { dismiss() } }
            }
        }
    }
}
