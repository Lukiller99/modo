import SwiftUI

/// "Clean disk" screen: measures, lets you choose what to delete and shows the result.
struct CleanView: View {
    let store: ModoStore

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: L("Limpiar disco"), subtitle: subtitle, backTitle: L("Disco")) { store.closeClean() }
            switch store.cleanPhase {
            case .scanning, .none:
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("Midiendo qué ocupa espacio…")).foregroundStyle(.secondary) }.card()
                Text(L("Todavía no borro nada.")).font(.caption).foregroundStyle(.secondary)
            case .ready:
                ready
            case .cleaning:
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("Limpiando…")).foregroundStyle(.secondary) }.card()
                if !store.cleanLog.isEmpty { LogView(lines: store.cleanLog) }
            case .done(let freed):
                done(freed)
            }
        }
    }

    private var subtitle: String? {
        switch store.cleanPhase {
        case .ready: L("Marca lo que quieres borrar.")
        default: nil
        }
    }

    // MARK: - List to choose from

    @ViewBuilder
    private var ready: some View {
        summary
        let order = store.cleanItems.sorted { $0.bytes > $1.bytes }
        let biggest = max(store.cleanItems.map(\.bytes).max() ?? 1, 1)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(L("Se puede borrar"))
                ForEach(order) { item in row(item, biggest: biggest) }
                if !store.cleanManual.isEmpty { manual.padding(.top, 6) }
            }
        }
        .frame(height: 330)
        VStack(spacing: 8) {
            Button { Task { await store.runClean() } } label: { Label(L("Limpiar lo marcado (%@)", size(store.cleanSelectedBytes)), systemImage: "sparkles") }
                .buttonStyle(PrimaryButtonStyle()).disabled(store.cleanSelectedBytes == 0)
            Button(L("Cancelar")) { store.closeClean() }.buttonStyle(SoftButtonStyle(fill: true))
        }
    }

    /// Summary: how much would be freed with what is checked
    private var summary: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: "sparkles", tint: Theme.accent, size: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(size(store.cleanSelectedBytes)).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                Text(L("se liberan con lo marcado")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.card()
    }

    /// Checkbox of a category, looked up by its id (not by position: the list can empty out while drawing)
    private func selection(_ id: String) -> Binding<Bool> {
        Binding(get: { store.cleanItems.first { $0.id == id }?.selected ?? false },
                set: { value in if let i = store.cleanItems.firstIndex(where: { $0.id == id }) { store.cleanItems[i].selected = value } })
    }

    private func row(_ item: ModoStore.CleanItem, biggest: Int64) -> some View {
        let isLeftovers = item.id == "leftovers"
        return VStack(alignment: .leading, spacing: 7) {
            Toggle(isOn: selection(item.id)) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.label).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Text(size(item.bytes)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(item.bytes == 0 ? Color.secondary : Color.primary)
                }
            }
            .toggleStyle(.checkbox)
            MeterBar(fraction: Double(item.bytes) / Double(biggest), tint: item.permanent ? Theme.warn : Theme.accent)
            if isLeftovers && item.selected && item.bytes > 0 {
                Label(L("Van a la Papelera: si algo hacía falta, lo recuperas de ahí."), systemImage: "arrow.uturn.backward.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if item.permanent && item.selected {
                Label(L("Se borra para siempre, no se puede deshacer."), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.warn)
            }
        }
        .card(padding: 10, highlighted: item.permanent && item.selected, tint: Theme.warn)
        .opacity(item.bytes == 0 ? 0.55 : 1)
    }

    private var manual: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.cleanManual) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(m.label).font(.caption.weight(.semibold)); Spacer(); Text(size(m.bytes)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        Text(m.hint).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }.padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Ocupa espacio pero no es caché")).font(.callout.weight(.medium))
                Text(L("Revísalo tú: no lo borro solo.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .card(padding: 10)
    }

    // MARK: - Resultado

    @ViewBuilder
    private func done(_ freed: Int64) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 32)).foregroundStyle(Theme.good)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Liberé %@", size(freed))).font(.title3.weight(.bold))
                Text(L("Listo, tu Mac respira mejor.")).font(.callout).foregroundStyle(.secondary)
            }
        }.card()
        if !store.cleanLog.isEmpty { LogView(lines: store.cleanLog) }
        HStack(spacing: 8) {
            Button(L("Volver a medir")) { Task { await store.startCleanAudit() } }.buttonStyle(SoftButtonStyle(fill: true))
            Button(L("Cerrar")) { store.closeClean() }.buttonStyle(PrimaryButtonStyle())
        }
    }
}
