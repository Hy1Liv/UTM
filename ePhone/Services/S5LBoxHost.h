//
//  S5LBoxHost.h
//  ePhone
//
//  Opens S5LBox's iPhone 3G machine list inside ePhone.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Creates S5LBox's root screen and performs the small amount of setup its
/// app delegate would normally do. Call on the main thread.
UIViewController *S5LBoxMakeRootViewController(void);

NS_ASSUME_NONNULL_END
