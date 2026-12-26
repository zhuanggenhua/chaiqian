#include "CantonBattle.h"
#include "ExhaustSpacing.h"
#include "Presentation/ProjectileProfile.h"

FVector FFlight::Position(double Seconds) const
{
    if(Shell)return Start+Via*Seconds-FVector(0,0,490.5*Seconds*Seconds);
    const double A=FMath::Clamp(Seconds/Duration,0.,1.);
    const double B=1.-A;
    const FVector Guided=Planned?
        Start*(B*B*B)+Via*(3*B*B*A)+Apex*(3*B*A*A)+Goal*(A*A*A):
        FMath::Lerp(Start,Goal,A);
    // Initial derivative equals the launcher's lateral velocity. Guidance
    // removes the offset and its derivative before the prescribed endpoint.
    return Guided+SideVelocity*(Seconds*B*B*FMath::Exp(-2.6*Seconds));
}

bool FFlight::Advance(float Dt,FHitResult& Hit,
    TFunctionRef<bool(FVector,FVector,FHitResult&)> Trace,
    TFunctionRef<void(FVector,FVector)> Exhaust)
{
    const double Begin=FMath::Max(0.f,T);
    T=FMath::Min(Duration,T+Dt);
    if(T<=Begin)return false;
    // Cover the whole swept arc even when one display frame spans a turn.
    // Do not generate an exhaust sample beyond the very first blocker.
    const int32 Steps=FMath::Max(1,FMath::CeilToInt((T-Begin)*120.));
    for(int32 I=1;I<=Steps;++I)
    {
        const double Key=FMath::Lerp(Begin,double(T),double(I)/Steps);
        const FVector Next=Position(Key);
        // The sight ray ends *on* the surface. Chaos may exclude the far
        // endpoint at float precision. Include it in the last rocket sweep
        // without lengthening the actual path, damage or exhaust.
        const bool Terminal=!Shell&&!Planned&&I==Steps&&T==Duration;
        const FVector TraceEnd=Terminal?Next+(Next-Last).GetSafeNormal()*.5:Next;
        bool Block=Trace(Last,TraceEnd,Hit);
        if(Block&&Terminal)
        {
            const double Travel=FVector::Distance(Last,Next);
            Block=FVector::Distance(Last,Hit.ImpactPoint)<=Travel+.05;
            if(Block&&Travel>UE_SMALL_NUMBER)
                Hit.Time=FMath::Min(1.f,float(FVector::Distance(Last,Hit.ImpactPoint)/Travel));
        }
        const FVector End=Block?Hit.ImpactPoint:Next;
        if(!Shell)
        {
            const FVector Segment=End-Last;
            const double Length=Segment.Size();
            const FVector Direction=Segment.GetSafeNormal();
            // Distance in cm, independent of both the render and sweep rates.
            // The three staggered salvo lanes have a slightly broader wake.
            const double Spacing=CantonExhaust::Spacing(Planned);
            while(WakeDistance+Length>=Spacing)
            {
                const FVector Nose=Last+Direction*(Spacing-WakeDistance);
                if(FVector::DistSquared(Nose,Start)>FMath::Square(CantonProjectile::PlumeStart))
                    Exhaust(Nose-Direction*CantonProjectile::PlumeStart,Direction);
                WakeDistance-=Spacing;
            }
            WakeDistance+=Length;
        }
        Last=End;
        if(Block)
        {
            const double Blend=(I-1+double(Hit.Time))/Steps;
            T=float(FMath::Lerp(Begin,double(T),Blend));
            return true;
        }
    }
    return false;
}

#if !UE_BUILD_SHIPPING
void FFlight::VerifyPath()
{
    static const bool Checked=[]()
    {
        FFlight Sample;
        Sample.Start=Sample.Last=FVector::ZeroVector;
        Sample.Goal=FVector(12900,0,0);
        Sample.Duration=1.f;
        Sample.SideVelocity=FVector(0,1800,0);
        const bool Inertia=Sample.Position(.2).Y>130&&Sample.Position(.2).Y<140;
        const bool Endpoint=Sample.Position(1.).Equals(Sample.Goal,.01);
        // A thin plate away from the straight chord. A one-frame leap from
        // Start to Goal would miss it. Exhaust must stop on the near side.
        auto Plate=[](FVector From,FVector To,FHitResult& Contact)
        {
            if(From.X>2580.||To.X<2580.)return false;
            const double Fraction=(2580.-From.X)/(To.X-From.X);
            Contact.ImpactPoint=FMath::Lerp(From,To,Fraction);
            Contact.Time=float(Fraction);
            return Contact.ImpactPoint.Y>120.;
        };
        bool FirstHit=true;
        for(float FrameTime:{1.f,1.f/30.f,1.f/144.f})
        {
            FFlight Test=Sample;
            FHitResult Hit;
            int32 Samples=0;
            bool Stopped=false;
            FVector Previous=Test.Start;
            while(Test.T<Test.Duration&&!Stopped)
                Stopped=Test.Advance(FrameTime,Hit,Plate,[&](FVector At,FVector Axis)
                {
                    ++Samples;
                    const FVector Nose=At+Axis*CantonProjectile::PlumeStart;
                    const double Step=FVector::Distance(Nose,Previous);
                    FirstHit&=At.X>0.&&At.X<Nose.X&&Nose.X<=2580.;
                    FirstHit&=Samples==1?(Step>659.5&&Step<660.1):(Step>109.8&&Step<110.1);
                    Previous=Nose;
                });
            // 25.86 m to the plate. Of 23 spatial stamps, the first five
            // would fall inside the launcher with the actual 6.36 m offset.
            FirstHit&=Stopped&&Test.Last.Equals(Sample.Position(.2),.1)&&Samples==18;
        }
        auto EndpointWall=[](double Surface)
        {
            FFlight Test;
            Test.Start=Test.Last=FVector::ZeroVector;
            Test.Goal=FVector(12900,0,0);Test.Duration=1;
            FHitResult Hit;
            return Test.Advance(1,Hit,[Surface](FVector From,FVector To,FHitResult& H){
                if(To.X<=Surface||From.X>Surface)return false;
                H.ImpactPoint=FVector(Surface,0,0);
                H.Time=float((Surface-From.X)/(To.X-From.X));
                return true;
            },[](FVector,FVector){});
        };
        FirstHit&=EndpointWall(12900)&&!EndpointWall(12900.25);
        UE_LOG(LogTemp,Display,TEXT("Flight path test inertia=%d endpoint=%d firstHit=%d"),Inertia,Endpoint,FirstHit);
        return Inertia&&Endpoint&&FirstHit;
    }();
    ensureAlwaysMsgf(Checked,TEXT("Canton projectile path regression"));
}
#endif
