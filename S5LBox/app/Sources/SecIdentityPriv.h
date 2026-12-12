//
//  SecIdentityPriv.h
//  S5LBox
//
//  Declares the Security framework's private SecIdentityCreate, which S5LBox
//  uses to build the guest TLS identity. The symbol is present on iOS; only
//  the public header is missing.
//

#ifndef SecIdentityPriv_h
#define SecIdentityPriv_h

#import <Security/Security.h>

SecIdentityRef SecIdentityCreate(CFAllocatorRef allocator,
                                 SecCertificateRef certificate,
                                 SecKeyRef privateKey);

#endif /* SecIdentityPriv_h */
