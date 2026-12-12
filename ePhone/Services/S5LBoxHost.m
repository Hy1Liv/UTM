//
//  S5LBoxHost.m
//  ePhone
//
//  S5LBox is MIT licensed. Its engine and UI are compiled into ePhone.
//

#import "S5LBoxHost.h"
#import "VMInstanceListViewController.h"
#import "VMSettings.h"
#import "VMIPALibrary.h"
#import "VMFirmwareDownloader.h"
#import "VMFirmwareImporter.h"

// S5LBox's AppDelegate kept the screen awake while firmware was downloading or
// importing. ePhone owns the lifecycle, so this small observer does that job.
@interface S5LBoxHost : NSObject
+ (instancetype)sharedHost;
@end

@implementation S5LBoxHost {
    BOOL _holdingIdleTimer;
    BOOL _previousIdleTimerDisabled;
}

+ (instancetype)sharedHost {
    static S5LBoxHost *host;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ host = [S5LBoxHost new]; });
    return host;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [NSNotificationCenter.defaultCenter addObserver:self
            selector:@selector(firmwareActivityChanged)
            name:VMFirmwareImportDidChangeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self
            selector:@selector(firmwareActivityChanged)
            name:VMFirmwareDownloadDidChangeNotification object:nil];
    }
    return self;
}

- (void)firmwareActivityChanged {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self firmwareActivityChanged];
        });
        return;
    }

    BOOL running = VMFirmwareImporter.sharedImporter.isRunning ||
                   VMFirmwareDownloader.sharedDownloader.running;
    UIApplication *application = UIApplication.sharedApplication;
    if (running && !_holdingIdleTimer) {
        _previousIdleTimerDisabled = application.idleTimerDisabled;
        application.idleTimerDisabled = YES;
        _holdingIdleTimer = YES;
    } else if (!running && _holdingIdleTimer) {
        application.idleTimerDisabled = _previousIdleTimerDisabled;
        _holdingIdleTimer = NO;
    }
}

@end

// The S5LBox list sets its own Edit button in viewDidLoad. Add Close after it
// has done so, otherwise the button is replaced before the screen appears.
@interface S5LBoxInstanceListViewController : VMInstanceListViewController
@end

@implementation S5LBoxInstanceListViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    __weak S5LBoxInstanceListViewController *weakSelf = self;
    UIBarButtonItem *close = [[UIBarButtonItem alloc] initWithTitle:@"Close"
        style:UIBarButtonItemStylePlain target:nil action:nil];
    close.primaryAction = [UIAction actionWithHandler:^(__unused UIAction *action) {
        [weakSelf.navigationController dismissViewControllerAnimated:YES completion:nil];
    }];

    NSArray<UIBarButtonItem *> *existing = self.navigationItem.leftBarButtonItems;
    if (existing.count == 0 && self.navigationItem.leftBarButtonItem) {
        existing = @[ self.navigationItem.leftBarButtonItem ];
    }
    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray arrayWithObject:close];
    [items addObjectsFromArray:existing ?: @[]];
    self.navigationItem.leftBarButtonItems = items;
}

@end

UIViewController *S5LBoxMakeRootViewController(void) {
    (void)[S5LBoxHost sharedHost];

    // These are the launch steps S5LBox's own AppDelegate performs. ePhone owns
    // the app lifecycle, so we do them here before showing the machine list.
    VMSettings *settings = [VMSettings sharedSettings];
    [settings ensureUserVisibleDirectories];
    [VMIPALibrary directoryWithError:NULL];
    (void)[VMFirmwareDownloader sharedDownloader];

    S5LBoxInstanceListViewController *list =
        [[S5LBoxInstanceListViewController alloc] init];

    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:list];
    navigation.navigationBar.prefersLargeTitles = YES;
    return navigation;
}
