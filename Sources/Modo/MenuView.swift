import ModoKit
import SwiftUI

/// Widget «Modos» (el rayo de la barra de menú): cabecera → modos → acciones.
/// Las pantallas de confirmar y de trabajo reemplazan el contenido. Editar modos vive en el Panel de control; limpiar disco, en el widget Disco.
struct MenuView: View {
    let store: ModoStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch store.phase {
            case .idle:
                home
            case .previewing(let name):
                ScreenHeader(title: ModeStyle.pretty(name), subtitle: L("Mirando qué cambiaría…")) { store.cancel() }
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("Simulando, no toco nada todavía.")).foregroundStyle(.secondary) }.card()
            case .confirming(let name, let apps):
                confirmation(name, apps: apps)
            case .working(let name):
                working(name)
            case .finished(let name, let ok):
                finished(name, ok: ok)
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    // MARK: - Inicio

    private var home: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            modes
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ModoLogo(size: 32)
            Text("Modo").font(.title3.weight(.bold))
            Spacer()
            StatusPill(text: store.current.map { L("Activo: %@", ModeStyle.pretty($0)) } ?? L("Sin modo activo"), active: store.current != nil)
        }
    }

    private var modes: some View {
        let standard = store.profiles.filter { !$0.custom || $0.modifiesDefault }
        let own = store.profiles.filter { $0.custom && !$0.modifiesDefault }
        return VStack(alignment: .leading, spacing: 8) {
            if store.profiles.isEmpty {
                Text(L("No encuentro modos. Revisa que exista %@.", store.scriptPath)).font(.callout).foregroundStyle(.secondary).card()
            }
            if !standard.isEmpty { SectionLabel(L("Modos")); ForEach(standard) { modeRow($0) } }
            if !own.isEmpty { SectionLabel(L("Tus modos")).padding(.top, 4); ForEach(own) { modeRow($0) } }
            Button { store.newProfile(); PanelController.shared.show(.modos) } label: {
                Label(L("Crear un modo nuevo"), systemImage: "plus").font(.callout.weight(.medium)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
            }
            .buttonStyle(.plain).padding(.top, own.isEmpty ? 4 : 0)
            Text(L("Toca un modo para ver qué cambia antes de aplicarlo.")).font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func modeRow(_ profile: ModoStore.Profile) -> some View {
        ModeRow(profile: profile, active: store.current == profile.id,
                open: { Task { await store.preview(profile.id) } },
                edit: { Task { await store.editProfile(profile); PanelController.shared.show(.modos) } },
                duplicate: { Task { await store.editProfile(profile, duplicate: true); PanelController.shared.show(.modos) } },
                editText: { store.edit(profile.id) },
                reveal: { store.revealFolder() },
                canDuplicate: !profile.custom || profile.modifiesDefault)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { Task { await store.stopMode() } } label: { Label(L("Detener y reabrir mis apps"), systemImage: "arrow.uturn.backward") }
                .buttonStyle(SoftButtonStyle(fill: true)).disabled(store.current == nil)
            Button { PanelController.shared.show() } label: { Image(systemName: "slider.horizontal.3") }
                .buttonStyle(SoftButtonStyle()).help(L("Abrir el Panel de control"))
            Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(SoftButtonStyle(tint: Theme.bad)).help(L("Salir de Modo"))
        }
    }

    // MARK: - Confirmar, trabajar, terminar

    private func confirmation(_ name: String, apps: [String]) -> some View {
        let style = ModeStyle.of(name)
        let desc = store.profiles.first(where: { $0.id == name })?.desc ?? ""
        return VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: ModeStyle.pretty(name)) { store.cancel() }
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: style.icon, tint: style.tint, size: 44)
                Text(desc.isEmpty ? L("Sin descripción.") : desc).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !store.previewDetails.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(L("Además hará"))
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(store.previewDetails, id: \.self) { DetailLine(raw: $0) }
                    }.card()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(apps.isEmpty ? L("Apps") : L("Se cerrarán %@ app%@", apps.count, apps.count == 1 ? "" : "s"))
                VStack(alignment: .leading, spacing: 10) {
                    if apps.isEmpty {
                        Label(L("No hay nada que cerrar."), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good)
                    } else {
                        FlowLayout(spacing: 6) { ForEach(apps, id: \.self) { Chip(text: $0, tint: Theme.warn) } }
                        Label(L("Guarda tu trabajo antes. Si una app tiene un diálogo de «guardar», seguirá abierta y te lo diré."), systemImage: "info.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.card()
            }
            VStack(spacing: 8) {
                Button { Task { await store.confirm() } } label: { Label(L("Activar %@", ModeStyle.pretty(name)), systemImage: "bolt.fill") }
                    .buttonStyle(PrimaryButtonStyle())
                Button(L("Cancelar")) { store.cancel() }.buttonStyle(SoftButtonStyle(fill: true))
            }
        }
    }

    private func working(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ModoLogo(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(name == "detener" ? L("Deteniendo el modo") : L("Cambiando a %@", ModeStyle.pretty(name))).font(.title3.weight(.bold))
                Text(name == "detener" ? L("Reabriendo tus apps…") : L("Esto tarda unos segundos.")).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(L("Trabajando…")).foregroundStyle(.secondary) }.card()
            if !store.log.isEmpty { LogView(lines: store.log) }
        }
    }

    private func finished(_ name: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 32)).foregroundStyle(ok ? Theme.good : Theme.bad)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ok ? (name == "detener" ? L("Modo detenido") : L("%@ activo", ModeStyle.pretty(name))) : L("Algo falló")).font(.title3.weight(.bold))
                    Text(ok ? (name == "detener" ? L("Tus apps vuelven a abrirse.") : L("Todo listo.")) : L("Mira el registro de abajo.")).font(.callout).foregroundStyle(.secondary)
                }
            }
            if !store.log.isEmpty { LogView(lines: store.log) }
            HStack(spacing: 8) {
                if store.stubborn, name != "detener" {
                    Button(L("Forzar el cierre")) { Task { await store.apply(name, hard: true) } }.buttonStyle(SoftButtonStyle(tint: Theme.warn, fill: true))
                }
                Button(L("Volver")) { store.cancel() }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

// MARK: - Piezas de la pantalla de inicio

/// Una fila de la lista de modos: icono, nombre, descripción y menú de edición
private struct ModeRow: View {
    let profile: ModoStore.Profile
    let active: Bool
    let open: () -> Void
    let edit: () -> Void
    let duplicate: () -> Void
    let editText: () -> Void
    let reveal: () -> Void
    let canDuplicate: Bool
    @State private var hovering = false

    /// «Game mode: cierra todo…» → «Cierra todo…» (el nombre ya está arriba)
    static func shortDesc(_ desc: String, name: String) -> String {
        guard let colon = desc.firstIndex(of: ":"), desc[..<colon].count <= name.count + 4 else { return desc }
        let rest = desc[desc.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    var body: some View {
        let style = ModeStyle.of(profile.id)
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    IconBadge(symbol: style.icon, tint: style.tint, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(ModeStyle.pretty(profile.id)).font(.callout.weight(.semibold))
                        }
                        Text(Self.shortDesc(profile.desc, name: ModeStyle.pretty(profile.id))).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button(L("Editar"), systemImage: "pencil", action: edit)
                if canDuplicate { Button(L("Duplicar como modo nuevo"), systemImage: "plus.square.on.square", action: duplicate) }
                Button(L("Editar como texto"), systemImage: "doc.text", action: editText)
                Button(L("Mostrar la carpeta de modos"), systemImage: "folder", action: reveal)
            } label: {
                Image(systemName: "ellipsis").font(.callout.weight(.semibold)).foregroundStyle(.secondary).frame(width: 26, height: 30).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.vertical, 10).padding(.leading, 10).padding(.trailing, 6)
        .solidCard(radius: Theme.corner, wash: active ? style.tint.opacity(0.10) : Color.primary.opacity(hovering ? 0.06 : 0))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
            .strokeBorder(active ? style.tint.opacity(0.55) : Color.primary.opacity(hovering ? 0.14 : 0.07), lineWidth: active ? 1.5 : 1))
        .onHover { hovering = $0 }
    }
}

/// Una línea de «Además hará»: «Encendiendo servicio: actions.runner.X» → título + detalle corto
private struct DetailLine: View {
    let raw: String

    private var parts: (title: String, value: String?) {
        guard let range = raw.range(of: ": ") else { return (raw, nil) }
        let value = String(raw[range.upperBound...]).replacingOccurrences(of: "actions.runner.", with: "runner · ")
        return (String(raw[..<range.lowerBound]), value)
    }

    private var symbol: String {
        let t = raw.lowercased()
        if t.hasPrefix("abriendo") || t.hasPrefix("url") { return "arrow.up.forward.app.fill" }
        if t.hasPrefix("encendiendo") { return "power.circle.fill" }
        if t.hasPrefix("apagando") { return "poweroff" }
        if t.hasPrefix("reabrir") { return "arrow.uturn.backward.circle.fill" }
        if t.contains("despierto") { return "sun.max.fill" }
        return "arrow.right.circle.fill"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol).font(.caption).foregroundStyle(Theme.accent).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(parts.title).font(.callout)
                if let value = parts.value { Text(value).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}
