import PingerNotifierCore
import PingerNotifierUI
import SwiftUI

/// Read-only list of the user's monitored devices (Pinger clients). No editing: devices and
/// ping intervals are managed on usepinger.com, which the toolbar and footer link to.
struct DeviceListView: View {
    let deviceList: DeviceListViewModel
    let navigation: AppNavigation
    let activation: ActivationViewModel

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    DeviceListSections(viewModel: deviceList)

                    Section {
                        Button(AppCopy.Status.signOut, role: .destructive) {
                            Task { await activation.signOut() }
                        }
                    }
                }
                .onChange(of: navigation.focusedDeviceDocumentID, initial: true) { _, id in
                    scroll(proxy, to: id)
                }
                .onChange(of: deviceList.devices) { _, _ in
                    scroll(proxy, to: navigation.focusedDeviceDocumentID)
                }
            }
            .navigationTitle(AppCopy.Devices.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Link(destination: AppCopy.websiteURL) {
                        Label(AppCopy.Devices.manageOnWebsite, systemImage: "safari")
                    }
                }
            }
        }
    }

    /// Scrolls to a tapped notification's device once it is in the list, then clears the focus.
    private func scroll(_ proxy: ScrollViewProxy, to id: String?) {
        guard let id, deviceList.devices.contains(where: { $0.id == id }) else { return }
        withAnimation { proxy.scrollTo(id, anchor: .top) }
        navigation.focusedDeviceDocumentID = nil
    }
}

#if DEBUG
#Preview("Devices") {
    let deviceList = DeviceListViewModel(provider: PreviewDeviceListProvider())
    deviceList.setOwner("preview-user")
    return DeviceListView(
        deviceList: deviceList,
        navigation: AppNavigation(),
        activation: .preview()
    )
}
#endif
