//
//  TemporaryHost.h
//  Moonlight
//
//  Created by Cameron Gutman on 12/1/15.
//  Copyright © 2015 Moonlight Stream. All rights reserved.
//

#import "Utils.h"
#import "Host+CoreDataClass.h"

@class HostCustomResolution;

@interface TemporaryHost : NSObject

@property (atomic) State state;
@property (atomic) PairState pairState;
@property (atomic, nullable, retain) NSString * activeAddress;
@property (atomic, nullable, retain) NSString * currentGame;
@property (atomic) unsigned short httpsPort;
@property (atomic) BOOL isNvidiaServerSoftware;
@property (atomic) BOOL isFs;
@property (atomic) BOOL usesUSBStreamTunnel;
@property (atomic, copy) NSString *usbTunnelSessionID;

@property (atomic, nullable, retain) NSData *serverCert;
@property (atomic, nullable, retain) NSString *address;
@property (atomic, nullable, retain) NSString *externalAddress;
@property (atomic, nullable, retain) NSString *localAddress;
@property (atomic, nullable, retain) NSString *ipv6Address;
/// ET overlay address; never used as a physical or loopback connection address.
@property (atomic, nullable, copy) NSString *virtualIP;
@property (atomic, nullable, retain) NSString *mac;
@property (atomic, nullable, retain) NSString *controllerNavigationHighlightedAppID;
@property (atomic)                   int serverCodecModeSupport;

NS_ASSUME_NONNULL_BEGIN

@property (atomic, copy) NSArray<HostCustomResolution *> *customResolutions;
@property (atomic) NSInteger selectedResolutionIndex;

@property (atomic, retain) NSString *name;
@property (atomic, retain) NSString *uuid;
@property (atomic, retain) NSSet *appList;
- (void)rememberAddress:(nullable NSString *)address;
- (NSSet<NSString *> *)addressPoolSnapshot;
- (NSSet<NSString *> *)addressPoolDisplaySnapshot;
- (BOOL)isActiveAddress:(NSString *)address NS_SWIFT_NAME(isActiveAddress(_:));
- (void)updateAddressPoolAdding:(NSSet<NSString *> *)added removing:(NSSet<NSString *> *)removed NS_SWIFT_NAME(updateAddressPool(adding:removing:));

- (id) initFromHost:(Host*)host;

- (NSComparisonResult)compareName:(TemporaryHost *)other;

- (void) propagateChangesToParent:(Host*)host;

NS_ASSUME_NONNULL_END

@end
