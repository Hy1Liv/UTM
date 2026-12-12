//
//  S5LBoxView.swift
//  ePhone
//
//  Hosts S5LBox's iPhone OS 3.1.3 machine list.
//

import SwiftUI

struct S5LBoxView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        S5LBoxMakeRootViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
