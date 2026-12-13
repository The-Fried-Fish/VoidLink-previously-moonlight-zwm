//
//  HttpManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/16/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "HttpResponse.h"
#import "HttpRequest.h"
#import "StreamConfiguration.h"
#import "TemporaryHost.h"

@interface HttpManager : NSObject <NSURLSessionTaskDelegate>

@property (nonatomic) BOOL requiresPinnedServer;

- (id) initWithHost:(TemporaryHost*) host;
- (id) initWithAddress:(NSString*) hostAddressPortString httpsPort:(unsigned short) httpsPort serverCert:(NSData*) serverCert NS_SWIFT_NAME(init(address:httpsPort:serverCert:));
- (void) setServerCert:(NSData*) serverCert;
- (NSURLRequest*) newPairRequest:(NSData*)salt clientCert:(NSData*)clientCert;
- (NSURLRequest*) newUnpairRequest;
- (NSURLRequest*) newChallengeRequest:(NSData*)challenge;
- (NSURLRequest*) newChallengeRespRequest:(NSData*)challengeResp;
- (NSURLRequest*) newClientSecretRespRequest:(NSString*)clientPairSecret;
- (NSURLRequest*) newPairChallenge;
- (NSURLRequest*) newAppListRequest;
- (NSURLRequest*) newServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest;
- (NSURLRequest*) newLaunchOrResumeRequest:(NSString*)verb config:(StreamConfiguration*)config;
- (NSURLRequest*) newQuitAppRequest;
- (NSURLRequest*) newAppAssetRequestWithAppId:(NSString*)appId;
- (void) executeRequestSynchronously:(HttpRequest*)request;
- (void) executeRequestSynchronously:(HttpRequest*)request deadline:(dispatch_time_t)deadline;
// Cancels active requests and prevents this manager from starting another request.
- (void)cancelRequests;
- (NSURLRequest *)newHttpsRequestForPath:(NSString *)path queryItems:(NSArray<NSURLQueryItem *> *)queryItems timeout:(int)timeout NS_SWIFT_NAME(makeHTTPSRequest(path:queryItems:timeout:));
- (NSURLRequest *)newHttpsRequestForPath:(NSString *)path queryItems:(NSArray<NSURLQueryItem *> *)queryItems timeout:(int)timeout deadline:(dispatch_time_t)deadline NS_SWIFT_NAME(makeHTTPSRequest(path:queryItems:timeout:deadline:));

@end


